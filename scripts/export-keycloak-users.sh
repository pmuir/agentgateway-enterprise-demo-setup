#!/bin/bash

# Script to export users from a Keycloak realm using Admin REST API
# Usage: ./export-keycloak-users.sh <realm-name> [output-file] [admin-password]

set -e

REALM_NAME="${1:-demo}"
OUTPUT_FILE="${2:-${REALM_NAME}-users-export.json}"
ADMIN_PASSWORD="${3:-${KEYCLOAK_ADMIN_PASSWORD}}"
NAMESPACE="keycloak"
ADMIN_USER="admin"
KEYCLOAK_URL="http://localhost:8080"

echo "Exporting users from realm: ${REALM_NAME}"
echo "Output file: ${OUTPUT_FILE}"

# Get the Keycloak pod name
POD_NAME=$(kubectl get pods -n ${NAMESPACE} -l app=keycloak -o jsonpath='{.items[0].metadata.name}')

if [ -z "$POD_NAME" ]; then
    echo "Error: No Keycloak pod found in namespace ${NAMESPACE}"
    exit 1
fi

if [ -z "$ADMIN_PASSWORD" ]; then
    echo "Error: KEYCLOAK_ADMIN_PASSWORD environment variable not set and no password provided"
    echo "Usage: ./export-keycloak-users.sh <realm-name> [output-file] [admin-password]"
    exit 1
fi

echo "Found Keycloak pod: ${POD_NAME}"

# Set up port-forward
PREFERRED_PORT=8080
LOCAL_PORT=""
PORT_FORWARD_PID=""

# Function to check if a port is forwarding to Keycloak
check_keycloak_port() {
    local port=$1
    # Try to access Keycloak realms endpoint (should return 200 or 401, not 404)
    local response=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${port}/realms/master" 2>/dev/null || echo "000")
    # 200 means successful, 401 means unauthorized (expected), but 404 means not found
    if [ "$response" = "200" ] || [ "$response" = "401" ]; then
        return 0
    fi
    # Also check the well-known endpoint
    response=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${port}/realms/master/.well-known/openid-configuration" 2>/dev/null || echo "000")
    if [ "$response" = "200" ]; then
        return 0
    fi
    return 1
}

# Find an available port
find_available_port() {
    local port=$PREFERRED_PORT
    while lsof -Pi :${port} -sTCP:LISTEN -t >/dev/null 2>&1; do
        # Check if it's actually forwarding to Keycloak
        if check_keycloak_port ${port}; then
            echo ${port}
            return 0
        fi
        port=$((port + 1))
        if [ $port -gt 65535 ]; then
            echo ""
            return 1
        fi
    done
    echo ${port}
}

# Check if preferred port is available and forwarding to Keycloak
if lsof -Pi :${PREFERRED_PORT} -sTCP:LISTEN -t >/dev/null 2>&1 ; then
    echo "Port ${PREFERRED_PORT} is already in use. Checking if it's a Keycloak port-forward..."
    if check_keycloak_port ${PREFERRED_PORT}; then
        echo "Using existing port-forward on port ${PREFERRED_PORT}"
        LOCAL_PORT=${PREFERRED_PORT}
        KEYCLOAK_URL="http://localhost:${LOCAL_PORT}"
        USE_EXISTING_PORT_FORWARD=true
    else
        echo "Port ${PREFERRED_PORT} is in use but not forwarding to Keycloak. Finding available port..."
        LOCAL_PORT=$(find_available_port)
        if [ -z "$LOCAL_PORT" ]; then
            echo "Error: Could not find an available port"
            exit 1
        fi
        USE_EXISTING_PORT_FORWARD=false
    fi
else
    LOCAL_PORT=${PREFERRED_PORT}
    USE_EXISTING_PORT_FORWARD=false
fi

if [ "$USE_EXISTING_PORT_FORWARD" = false ]; then
    echo "Setting up port-forward to Keycloak on port ${LOCAL_PORT}..."
    KEYCLOAK_URL="http://localhost:${LOCAL_PORT}"
    kubectl port-forward -n ${NAMESPACE} ${POD_NAME} ${LOCAL_PORT}:8080 > /tmp/keycloak-port-forward.log 2>&1 &
    PORT_FORWARD_PID=$!
    
    # Wait for port-forward to be ready (with retries)
    echo "Waiting for port-forward to be ready..."
    MAX_RETRIES=15
    RETRY_COUNT=0
    while [ $RETRY_COUNT -lt $MAX_RETRIES ]; do
        sleep 1
        if check_keycloak_port ${LOCAL_PORT}; then
            echo "Port-forward is ready on port ${LOCAL_PORT}!"
            break
        fi
        RETRY_COUNT=$((RETRY_COUNT + 1))
    done
    
    if [ $RETRY_COUNT -eq $MAX_RETRIES ]; then
        echo "Error: Port-forward failed to become ready"
        echo "Port-forward log:"
        cat /tmp/keycloak-port-forward.log 2>/dev/null || true
        if [ -n "$PORT_FORWARD_PID" ]; then
            kill $PORT_FORWARD_PID 2>/dev/null || true
        fi
        exit 1
    fi
fi

# Cleanup function to kill port-forward on exit (only if we started it)
cleanup() {
    if [ "$USE_EXISTING_PORT_FORWARD" = false ] && [ -n "$PORT_FORWARD_PID" ]; then
        echo "Cleaning up port-forward..."
        kill $PORT_FORWARD_PID 2>/dev/null || true
    fi
}
trap cleanup EXIT

# Verify Keycloak is accessible
echo "Verifying Keycloak is accessible..."
if ! check_keycloak_port ${LOCAL_PORT}; then
    echo "Error: Keycloak is not accessible on port ${LOCAL_PORT}"
    exit 1
fi

# Get admin access token
echo "Authenticating with Keycloak Admin API..."
TOKEN_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "${KEYCLOAK_URL}/realms/master/protocol/openid-connect/token" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    --data-urlencode "username=${ADMIN_USER}" \
    --data-urlencode "password=${ADMIN_PASSWORD}" \
    -d "grant_type=password" \
    -d "client_id=admin-cli")

HTTP_CODE=$(echo "$TOKEN_RESPONSE" | tail -n1)
TOKEN_BODY=$(echo "$TOKEN_RESPONSE" | sed '$d')

if [ "$HTTP_CODE" != "200" ]; then
    echo "Error: Failed to authenticate. HTTP status: ${HTTP_CODE}"
    echo "Response: ${TOKEN_BODY}"
    exit 1
fi

ACCESS_TOKEN=$(echo "$TOKEN_BODY" | jq -r '.access_token // empty' 2>/dev/null)

if [ -z "$ACCESS_TOKEN" ] || [ "$ACCESS_TOKEN" = "null" ]; then
    echo "Error: Failed to obtain access token from response."
    echo "Response: ${TOKEN_BODY}"
    exit 1
fi

# Export users from the realm
echo "Fetching users from realm ${REALM_NAME}..."
curl -s -X GET "${KEYCLOAK_URL}/admin/realms/${REALM_NAME}/users" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}" \
    -H "Content-Type: application/json" | jq '.' > ${OUTPUT_FILE}

if [ ! -s "${OUTPUT_FILE}" ]; then
    echo "Error: Failed to export users or no users found"
    exit 1
fi

echo "✅ Export completed successfully!"
echo "Users exported to: ${OUTPUT_FILE}"

# Show summary
USER_COUNT=$(jq '. | length' ${OUTPUT_FILE} 2>/dev/null || echo "0")
FILE_SIZE=$(ls -lh ${OUTPUT_FILE} | awk '{print $5}')
echo "📊 Summary: ${USER_COUNT} users exported, file size: ${FILE_SIZE}"

