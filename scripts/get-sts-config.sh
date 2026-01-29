#!/bin/bash
set -e

# Script to fetch STS well-known configuration from Gloo Gateway

OUTPUT_FILE="${1:-sts-config.json}"
LOCAL_PORT="${2:-18080}"
NAMESPACE="gloo-system"
SERVICE="gloo-gateway"
SERVICE_PORT="7777"
WELL_KNOWN_PATH="/.well-known/oauth-authorization-server"

echo "=== Fetching STS Well-Known Configuration ==="
echo ""

# Start port-forward in background
echo "Setting up port-forward to ${SERVICE}.${NAMESPACE}:${SERVICE_PORT}..."
kubectl port-forward -n ${NAMESPACE} svc/${SERVICE} ${LOCAL_PORT}:${SERVICE_PORT} > /dev/null 2>&1 &
PF_PID=$!

# Ensure port-forward is killed on exit
trap "kill ${PF_PID} 2>/dev/null || true" EXIT

# Wait for port-forward to be ready
echo "Waiting for port-forward to be ready..."
sleep 2

# Fetch the configuration
WELL_KNOWN_URL="http://localhost:${LOCAL_PORT}${WELL_KNOWN_PATH}"
echo "Fetching from: ${WELL_KNOWN_URL}"
echo ""

RESULT=$(curl -s "${WELL_KNOWN_URL}")

# Check if we got a result
if [ -z "$RESULT" ]; then
    echo "❌ Failed to fetch well-known configuration"
    exit 1
fi

echo "✓ Configuration fetched successfully"
echo ""

# Display formatted configuration
echo "Well-Known Configuration:"
echo "========================="
if command -v jq &> /dev/null; then
    echo "$RESULT" | jq '.'
else
    echo "$RESULT"
fi
echo ""

# Save to file if requested
if [ -n "$OUTPUT_FILE" ]; then
    if command -v jq &> /dev/null; then
        echo "$RESULT" | jq '.' > "$OUTPUT_FILE"
    else
        echo "$RESULT" > "$OUTPUT_FILE"
    fi
    echo "✓ Configuration saved to: $OUTPUT_FILE"
    echo ""
fi

# Extract and display key endpoints
echo "Key Endpoints:"
echo "=============="
if command -v jq &> /dev/null; then
    TOKEN_ENDPOINT=$(echo "$RESULT" | jq -r '.token_endpoint // "not found"')
    ISSUER=$(echo "$RESULT" | jq -r '.issuer // "not found"')
    JWKS_URI=$(echo "$RESULT" | jq -r '.jwks_uri // "not found"')
    
    echo "  Issuer: ${ISSUER}"
    echo "  Token Endpoint: ${TOKEN_ENDPOINT}"
    echo "  JWKS URI: ${JWKS_URI}"
    
    # Check if token_endpoint is cluster-accessible
    echo ""
    echo "Token Endpoint Analysis:"
    if [[ "$TOKEN_ENDPOINT" == http://* ]] || [[ "$TOKEN_ENDPOINT" == https://* ]]; then
        if [[ "$TOKEN_ENDPOINT" == *".svc.cluster.local"* ]]; then
            echo "  ✓ Token endpoint uses cluster-local DNS"
        else
            echo "  ⚠️  Token endpoint may not be accessible from within cluster"
            echo "  💡 Consider setting STS_TOKEN_ENDPOINT_OVERRIDE to:"
            echo "     http://gloo-gateway.gloo-system.svc.cluster.local:7777/oauth2/token"
        fi
    else
        echo "  ⚠️  Token endpoint missing http:// protocol"
        echo "  💡 Consider setting STS_TOKEN_ENDPOINT_OVERRIDE to:"
        echo "     http://gloo-gateway.gloo-system.svc.cluster.local:7777/oauth2/token"
    fi
else
    echo "  (Install jq locally for formatted output)"
    echo "$RESULT"
fi

echo ""
echo "Token Endpoint Value:"
echo "====================="
if command -v jq &> /dev/null; then
    TOKEN_ENDPOINT_VALUE=$(echo "$RESULT" | jq -r '.token_endpoint')
    echo "${TOKEN_ENDPOINT_VALUE}"
    echo ""
    echo "With http:// prefix for cluster use:"
    echo "http://${TOKEN_ENDPOINT_VALUE}"
fi

echo ""
echo "=== Fetching JWKS Keys ==="
echo ""

# Try common JWKS endpoints
JWKS_ENDPOINTS=(
    "/.well-known/jwks.json"
    "/oauth2/keys"
    "/.well-known/keys"
    "/jwks"
)

if command -v jq &> /dev/null; then
    # First check if jwks_uri is in the well-known config
    JWKS_URI=$(echo "$RESULT" | jq -r '.jwks_uri // empty')
    
    if [ -n "$JWKS_URI" ]; then
        echo "Found jwks_uri in configuration: ${JWKS_URI}"
        JWKS_PATH=$(echo "$JWKS_URI" | sed 's|.*://[^/]*||')
        JWKS_ENDPOINTS=("$JWKS_PATH" "${JWKS_ENDPOINTS[@]}")
    fi
    
    # Try each endpoint
    for JWKS_PATH in "${JWKS_ENDPOINTS[@]}"; do
        JWKS_URL="http://localhost:${LOCAL_PORT}${JWKS_PATH}"
        echo "Trying: ${JWKS_URL}"
        
        JWKS_RESPONSE=$(curl -s -w "\n%{http_code}" "${JWKS_URL}")
        HTTP_CODE=$(echo "$JWKS_RESPONSE" | tail -n 1)
        RESPONSE_BODY=$(echo "$JWKS_RESPONSE" | sed '$d')
        
        if [ "$HTTP_CODE" = "200" ] && [ -n "$RESPONSE_BODY" ]; then
            echo "✓ Found JWKS endpoint!"
            echo ""
            echo "JWKS Keys:"
            echo "=========="
            echo "$RESPONSE_BODY" | jq '.'
            echo ""
            
            # Count the keys
            KEY_COUNT=$(echo "$RESPONSE_BODY" | jq '.keys | length' 2>/dev/null)
            if [ -n "$KEY_COUNT" ] && [ "$KEY_COUNT" != "null" ]; then
                echo "Number of keys: ${KEY_COUNT}"
                
                # Display key IDs
                echo ""
                echo "Key IDs:"
                echo "$RESPONSE_BODY" | jq -r '.keys[] | "  - kid: \(.kid // "N/A"), kty: \(.kty // "N/A"), alg: \(.alg // "N/A")"' 2>/dev/null
            fi
            
            break
        else
            echo "  → HTTP ${HTTP_CODE} (not found)"
        fi
    done
    
    if [ "$HTTP_CODE" != "200" ]; then
        echo ""
        echo "⚠️  Could not find JWKS endpoint"
    fi
fi

echo ""
echo "✓ Done"