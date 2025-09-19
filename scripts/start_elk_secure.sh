#!/bin/bash

# Load environment variables
if [ -f ../.env ]; then
  source ../.env
else
  echo "❌ .env file not found. Please create it from .env.example"
  exit 1
fi

# --- Configuration ---
ES_CONTAINER_NAME="elasticsearch-secured"
KIBANA_CONTAINER_NAME="kibana-secured"
NETWORK_NAME="elastic-net"

# --- Functions ---

stop_and_remove_container() {
    local container_name=$1
    if [ "$(docker ps -a -q -f name=^/${container_name}$)" ]; then
        echo "🔁 Stopping and removing container: ${container_name}"
        docker stop "${container_name}" && docker rm "${container_name}"
    fi
}

create_docker_network() {
    docker network inspect "$NETWORK_NAME" >/dev/null 2>&1 || docker network create "$NETWORK_NAME"
}

check_vm_max_map_count() {
    echo "🔍 Checking vm.max_map_count..."
    current=$(sysctl -n vm.max_map_count)
    required=262144

    if [ "$current" -lt "$required" ]; then
        echo -e "\n❌ ERROR: vm.max_map_count is $current, required is $required."

        read -p "👉 Set it permanently and apply now? (y/n): " confirm
        if [[ "$confirm" =~ ^[Yy]$ ]]; then
            echo "⚙️ Setting vm.max_map_count=$required"
            echo "vm.max_map_count=$required" | sudo tee -a /etc/sysctl.conf >/dev/null
            sudo sysctl -w vm.max_map_count=$required
            sudo sysctl -p
            echo "✅ Updated and applied."
        else
            echo "❌ Exiting. Please update manually and retry."
            exit 1
        fi
    else
        echo "✅ vm.max_map_count is OK ($current)"
    fi
}

check_disk_space() {
    echo "💽 Checking disk space..."
    usage=$(df / | awk 'NR==2 {print $5}' | tr -d '%')
    if [ "$usage" -ge 90 ]; then
        echo "❌ Disk usage is at ${usage}%. Cleanup required."
        echo "Tip: Run 'docker system prune -a --volumes'"
        exit 1
    else
        echo "✅ Disk usage is OK (${usage}%)"
    fi
}

start_elasticsearch() {
    echo "🚀 Starting Elasticsearch v${ELASTIC_VERSION}"
    docker run -d \
        --name "${ES_CONTAINER_NAME}" \
        --network "$NETWORK_NAME" \
        -p 9200:9200 \
        -e "discovery.type=single-node" \
        -e "xpack.security.enabled=true" \
        -e "ELASTIC_PASSWORD=${ELASTIC_PASSWORD}" \
        -e "ES_JAVA_OPTS=-Xms${ELASTIC_HEAP_SIZE} -Xmx${ELASTIC_HEAP_SIZE}" \
        -v "$(pwd)/../config/elasticsearch.yml:/usr/share/elasticsearch/config/elasticsearch.yml" \
        docker.elastic.co/elasticsearch/elasticsearch:"${ELASTIC_VERSION}"
}

wait_for_elasticsearch() {
    echo "⏳ Waiting for Elasticsearch..."
    until curl -s -o /dev/null -w '%{http_code}' -u "elastic:${ELASTIC_PASSWORD}" http://localhost:9200/_cluster/health | grep -q "200"; do
        echo "⌛ Still waiting..."
        sleep 5
    done
    echo "✅ Elasticsearch is ready!"
}

set_kibana_system_password() {
    echo "🔐 Setting kibana_system password"
    curl -s -u "elastic:${ELASTIC_PASSWORD}" \
        -X POST "http://localhost:9200/_security/user/kibana_system/_password" \
        -H "Content-Type: application/json" \
        -d "{\"password\": \"${KIBANA_SYSTEM_PASSWORD}\"}"
    
    sleep 2

    echo "🔐 Creating kibana_admin user"
    curl -s -X POST "http://localhost:9200/_security/user/kibana_admin" \
        -u "elastic:${ELASTIC_PASSWORD}" \
        -H "Content-Type: application/json" \
        -d "{
            \"password\": \"${KIBANA_PASSWORD_ADMIN}\",
            \"roles\": [\"superuser\"],
            \"full_name\": \"Admin User\",
            \"email\": \"admin@example.com\"
        }"
}

start_kibana() {
    echo "🚀 Starting Kibana v${ELASTIC_VERSION}"
    docker run -d \
        --name "${KIBANA_CONTAINER_NAME}" \
        --network "${NETWORK_NAME}" \
        -p 5601:5601 \
        -e "ELASTICSEARCH_HOSTS=[\"http://${ES_CONTAINER_NAME}:9200\"]" \
        -e "ELASTICSEARCH_USERNAME=kibana_system" \
        -e "ELASTICSEARCH_PASSWORD=${KIBANA_SYSTEM_PASSWORD}" \
        -v "$(pwd)/../config/kibana.yml:/usr/share/kibana/config/kibana.yml" \
        docker.elastic.co/kibana/kibana:"${ELASTIC_VERSION}"
}

# --- Main Execution ---

stop_and_remove_container "${ES_CONTAINER_NAME}"
stop_and_remove_container "${KIBANA_CONTAINER_NAME}"
create_docker_network
check_vm_max_map_count
check_disk_space
start_elasticsearch
wait_for_elasticsearch
set_kibana_system_password
start_kibana

# Output credentials
echo -e "\n\n🎉 ELK Stack is deployed securely!"
echo "======================================"
echo "🔑 SUPERUSER:"
echo "URL: http://localhost:9200"
echo "Username: elastic"
echo "Password: ${ELASTIC_PASSWORD}"
echo "--------------------------------------"
echo "📊 Kibana: http://localhost:5601"
echo "Username: kibana_system"
echo "Password: ${KIBANA_SYSTEM_PASSWORD}"
echo "======================================"
