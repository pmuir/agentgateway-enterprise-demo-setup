# Instructions for setting up an agentgateway enterprise demo env on GCP

## Introduction

This repo describes how to set up a full agentgateway enterprise setup on GCP. It uses the shared Keycloak as an IDP, uses external DNS to configure DNS, uses cert-manager to automatically generate TLS certs from lets-encrypt, and then deploys agent gateway enterprise to a GKE cluster.

## Prerequisites

Before starting this deployment, ensure you have the following tools installed and configured:

### Required Tools

Install and verify the following tools:

```bash
# Google Cloud SDK (gcloud) - Version 400.0.0 or later
# Install: https://cloud.google.com/sdk/docs/install
gcloud version

# kubectl - Version 1.25 or later  
# Install: gcloud components install kubectl
kubectl version --client

# Helm - Version 3.10 or later
# Install: https://helm.sh/docs/intro/install/
helm version

# OpenSSL - For generating passwords etc (usually pre-installed)
openssl version

# Go - For running password update tool
go version

```

> **Quick Install (macOS)**: `brew install google-cloud-sdk kubectl helm`  
> **Quick Install (Ubuntu)**: `sudo snap install google-cloud-sdk kubectl helm --classic`

### Required Permissions
Your Google Cloud account must have the following IAM roles:
- **Kubernetes Engine Admin** (`roles/container.admin`)
- **Compute Network Admin** (`roles/compute.networkAdmin`)
- **DNS Administrator** (`roles/dns.admin`) - if managing DNS through Google Cloud
- **Service Account User** (`roles/iam.serviceAccountUser`)
- **Project IAM Admin** (`roles/resourcemanager.projectIamAdmin`) - for creating service accounts and granting IAM policy bindings

### Required Configuration
- **Google Cloud DNS Managed Zone**: You must have a Google Cloud DNS managed zone for your domain
  - External DNS will automatically create A records for:
    - Keycloak hostname (e.g., `keycloak.yourdomain.com`)
    - Kagent Enterprise API hostname (e.g., `kagent-enterprise-api.yourdomain.com`)
    - Kagent Enterprise UI hostname (e.g., `kagent-enterprise.yourdomain.com`)
  - Your domain must be delegated to Google Cloud DNS nameservers
- **Email Address**: For Let's Encrypt certificate registration

### Helm Repositories
Add the required Helm repositories:
```bash
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo add jetstack https://charts.jetstack.io
helm repo add external-dns https://kubernetes-sigs.github.io/external-dns/
helm repo add codecentric https://codecentric.github.io/helm-charts
helm repo update
```

> **Note**: All repositories are now added for the installation.

### Google Cloud Project Setup
- Ensure you have a Google Cloud project with billing enabled
- Enable the following APIs:
  ```bash
  gcloud services enable container.googleapis.com
  gcloud services enable compute.googleapis.com
  gcloud services enable dns.googleapis.com
  ```

## Environment Setup

> **🔧 Configuration**: Set up your deployment environment variables and verify everything is ready before creating any infrastructure.  
> **⏱️ Duration**: ~5 minutes

### Create Environment File

1. **Create a `.env` file** with your deployment configuration:

```bash
cat > .env << 'EOF'
# ⚠️  CUSTOMIZE THESE VALUES FOR YOUR DEPLOYMENT
export PROJECT_ID="your-gcp-project-id"
export REGION="us-central1"  # Choose your preferred region
export DNS_DOMAIN="yourdomain.com"  # Your base domain for External DNS management
export KEYCLOAK_HOSTNAME="keycloak.yourdomain.com"
export AGENTGATEWAY_LICENSE_KEY="your-agentgateway-license-key-here"

# Cluster context name (will be set after cluster creation)
# export KUBE_CONTEXT=""
EOF
```

> **Security Note**: Never commit your `.env` file to version control. Consider using Google Secret Manager or similar for production deployments.

> **Important**: 
> - Replace the example domains with your actual domain names
> - You must have DNS management access for these domains  
> - The `.env` file is gitignored

2. **Source your environment configuration**:

```bash
source .env
```

3. **Set your active Google Cloud project**:

```bash
gcloud config set project ${PROJECT_ID}
```

> **Note**: While the automation scripts will handle this automatically, manual commands in this guide include this step for clarity.

### Pre-flight Checklist

3. **Before proceeding with cluster creation**, verify all prerequisites and configuration:

```bash
# Verify tool versions
echo "Checking tool versions..."
gcloud version | head -1
kubectl version --client --short
helm version --short
openssl version

# Verify Google Cloud authentication
echo -e "\nChecking Google Cloud authentication..."
gcloud auth list --filter=status:ACTIVE --format="table(account)"

# Verify project access
echo -e "\nChecking project access..."
gcloud projects describe $PROJECT_ID --format="value(projectId,name)"

# Verify required APIs are enabled
echo -e "\nChecking required APIs..."
gcloud services list --enabled --filter="name:(container.googleapis.com OR compute.googleapis.com OR dns.googleapis.com)" --format="table(name)"

# Verify environment variables are set
echo -e "\nChecking environment variables..."
echo "PROJECT_ID: $PROJECT_ID"
echo "REGION: $REGION"
echo "DNS_DOMAIN: $DNS_DOMAIN"
echo "KEYCLOAK_HOSTNAME: $KEYCLOAK_HOSTNAME"
echo "KAGENT_ENTERPRISE_API_HOSTNAME: $KAGENT_ENTERPRISE_API_HOSTNAME"
echo "KAGENT_ENTERPRISE_UI_HOSTNAME: $KAGENT_ENTERPRISE_UI_HOSTNAME"
echo "OPENAI_API_KEY: ${OPENAI_API_KEY:0:10}..." # Only show first 10 chars
```

✅ All tools installed and accessible  
✅ Google Cloud authenticated  
✅ Project exists and accessible  
✅ Required APIs enabled  
✅ Environment file (`.env`) created and sourced  
✅ OpenAI API key configured  
✅ DNS management access confirmed  

## Configure GKE

> **🚀 Ready to deploy**: With your environment configured, you can now create the GKE cluster.  
> **⏱️ Duration**: ~15-20 minutes (clusters need time to provision)

### Cluster Creation

1. **Create 4 GKE cluster**: 
   - `agentgateway-enterprise-cluster`

```bash
# Create cluster with Workload Identity enabled
for cluster in agentgateway-enterprise-cluster; do
  gcloud container clusters create \
    --region ${REGION} \
    --machine-type e2-standard-4 \
    --num-nodes 1 \
    --workload-pool="${PROJECT_ID}.svc.id.goog" \
    --async \
    $cluster
done
```

2. **Wait for all clusters to be ready**
```bash
# Wait for all clusters to be running
for cluster in agentgateway-enterprise-cluster; do 
  echo "Waiting for $cluster..."
  until gcloud container clusters describe $cluster --region=$REGION --format="value(status)" | grep -q RUNNING; do 
    echo "[$cluster] Still waiting..."
    sleep 30
  done
  echo "[$cluster] Ready"
done
echo "All clusters ready"
```

3. **Set up cluster context** and add them to your environment:

```bash
# Get cluster credentials and set context variable
gcloud container clusters get-credentials \
    --region ${REGION} \
    agentgateway-enterprise-cluster
export KUBE_CONTEXT=$(kubectl config current-context)


# Add context variables to your .env file for future sessions
cat >> .env << EOF

# Cluster context name (added after cluster creation)
export KUBE_CONTEXT="$KUBE_CONTEXT"
EOF
```

4. **Verify cluster connectivity**:

```bash
# Test connectivity to all clusters
echo "Testing cluster connectivity..."
kubectl get nodes --context=$KUBE_CONTEXT

echo "✅ All clusters are accessible"
```

> **Note**: The context variable is now saved to your `.env` file for future use.

### External DNS GCP resources

After creating cluster, set up the required GCP service accounts and configurations that will be used:

```bash
# Create a dedicated service account for External DNS (used across all clusters)
gcloud iam service-accounts create external-dns-sa \
  --display-name="External DNS Service Account" \
  --description="Service account for External DNS to manage Cloud DNS records across all clusters"

# Grant DNS Administrator permissions to the service account
gcloud projects add-iam-policy-binding ${PROJECT_ID} \
  --member="serviceAccount:external-dns-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
  --role="roles/dns.admin"

# Create or verify the Cloud DNS managed zone exists for your domain
gcloud dns managed-zones create ${DNS_DOMAIN//./-} \
  --dns-name=${DNS_DOMAIN}. \
  --description="Managed zone for ${DNS_DOMAIN}" \
  || echo "DNS zone may already exist"

# Verify the service account and DNS zone were created
echo "Verifying GCP configuration..."
gcloud iam service-accounts list --filter="email:external-dns-sa@${PROJECT_ID}.iam.gserviceaccount.com"
gcloud dns managed-zones list --filter="name:${DNS_DOMAIN//./-}"
```

### Private Artifact Registry Access (Optional)

This is only needed if you want access to dev builds rather than releases.

#### Step 1: Create Service Account and Grant Project Permissions

```bash
# Create a service account for Artifact Registry access
gcloud iam service-accounts create artifact-registry-sa \
    --display-name="Artifact Registry Service Account" \
    --description="Service account for accessing private Artifact Registry repositories"

# Grant necessary permissions to read from Artifact Registry
gcloud projects add-iam-policy-binding ${PROJECT_ID} \
    --member="serviceAccount:artifact-registry-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/artifactregistry.reader"
```

#### Step 2: Request IT to Grant Repository Access

**Contact your IT team** to grant access to the private repository `us-docker.pkg.dev/developers-369321/` for your service account.

Generate and send this Slack message:

```bash
# Generate the Slack message with variables substituted
cat << EOF
Hi IT team! 👋

I'm setting up a GKE cluster for our agentgateway enterprise demo and need access to our private Artifact Registry for dev builds.

**What I need:**
Grant read access to our private repository \`us-docker.pkg.dev/developers-369321/\` for my service account.

**Service Account Details:**
- Account: \`artifact-registry-sa@${PROJECT_ID}.iam.gserviceaccount.com\`
- Repository: \`developers-369321\` (location: \`us\`)
- Required Role: \`roles/artifactregistry.reader\`

**Command to run:**
\`\`\`bash
gcloud artifacts repositories add-iam-policy-binding developers-369321 \\
    --location=us \\
    --member="serviceAccount:artifact-registry-sa@${PROJECT_ID}.iam.gserviceaccount.com" \\
    --role="roles/artifactregistry.reader"
\`\`\`

This will allow my GKE nodes to pull dev build images from the private registry. Let me know when this is done so I can complete the cluster setup!

Thanks! 🙏
EOF
```

#### Step 3: Update Node Pool (After IT Grants Access)

Once IT has granted repository access, update the node pool to use the service account:

```bash
# Create a new node pool with the service account (cannot update existing node pool service account)
gcloud container node-pools create new-pool \
    --cluster=agentgateway-enterprise-cluster \
    --region=${REGION} \
    --service-account=artifact-registry-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --machine-type=e2-standard-4 \
    --disk-size=100 \
    --disk-type=pd-balanced \
    --num-nodes=1

# After confirming the new node pool works, delete the old one
# gcloud container node-pools delete default-pool \
#     --cluster=agentgateway-enterprise-cluster \
#     --region=${REGION}
```

> **Result**: All nodes in the cluster can now pull images from `us-docker.pkg.dev/developers-369321/` without any pod-level configuration.

You now need to delegate the the ${DNS_DOMAIN} to the managed zone that was just created. To do this run:

```bash
# Get the name servers for your managed zone (dots are replaced with hyphens in zone names)
gcloud dns record-sets list \
    --zone "${DNS_DOMAIN//./-}" \
    --name "${DNS_DOMAIN}." \
    --type NS
```

to get the name servers, then add them to the parent zone.


Install External DNS to the cluster:

```bash
# Install External DNS on cluster
helm upgrade --install external-dns external-dns/external-dns \
  --namespace external-dns \
  --create-namespace \
  --kube-context ${KUBE_CONTEXT} \
  --set provider.name=google \
  --set provider.google.project=${PROJECT_ID} \
  --set "domainFilters[0]=${DNS_DOMAIN}" \
  --set policy=sync \
  --set registry=txt \
  --set txtOwnerId=${PROJECT_ID} \
  --set serviceAccount.annotations."iam\.gke\.io/gcp-service-account"=external-dns-sa@${PROJECT_ID}.iam.gserviceaccount.com
```

Complete the Workload Identity setup by binding the Google Service Account to allow the Kubernetes service accounts to impersonate it:

```bash
# Bind the Google Service Account to allow the Kubernetes service accounts to impersonate it
gcloud iam service-accounts add-iam-policy-binding external-dns-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --role roles/iam.workloadIdentityUser \
    --member "serviceAccount:${PROJECT_ID}.svc.id.goog[external-dns/external-dns]"
```

**What this configures:**
- Shared External DNS service account for all clusters
- Cloud DNS managed zone for your domain
- GCP IAM service account with permissions on the zone
- External DNS controller runniung in the management cluster and keycloak cluster
- Cluster role bindings in the management cluster and keycloak cluster

## Setup ingress on the keycloak and management clusters

1. **Install nginx-ingress on the keycloak cluster**
```bash
helm upgrade --install nginx-ingress ingress-nginx/ingress-nginx \
  --namespace nginx \
  --create-namespace \
  --kube-context ${KUBE_CONTEXT}
```

2. **Verify ingress controllers are running**:
```bash
# Check ingress controller status
echo "Waiting for ingress controllers to be ready..."
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=ingress-nginx --timeout=300s -n nginx --context=$KUBE_CONTEXT

echo "✅ Ingress controllers are ready"
```

## Install cert-manager


4. **Install cert-manager so we can use TLS**
```bash
helm install cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --kube-context ${KUBE_CONTEXT} \
  --version v1.18.2 \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true
```

## Install keycloak

> **⏱️ Duration**: ~10 minutes

1. **Create the admin password**
```
export KEYCLOAK_ADMIN_PASSWORD=$(openssl rand -base64 32) && echo "Generated Keycloak admin password: $KEYCLOAK_ADMIN_PASSWORD"
```

2. Create the keycloak namespace
```
kubectl create ns keycloak
```

3. Update user passwords in the realm configuration

Before creating the config map, you should update the user passwords in your realm data:

```bash
cd tools/keycloak-password
go run update_passwords.go
cd ../..
```

This will:
- Generate secure random passwords for all users (admin, writer, reader)
- Update the password hashes in the realm file
- Display the new passwords in a formatted table
- Preserve all other user data and file structure

**Important**: Save the displayed passwords to your password manager as they won't be shown again.

For more details, see [`tools/keycloak-password/README.md`](tools/keycloak-password/README.md).

4. **Add the realm data to a config map for later import**
```bash
kubectl create configmap keycloak-realm-config \
  --namespace=keycloak \
  --context=${KUBE_CONTEXT} \
  --from-file=keycloak/realm-data/
```

5. **Add lets-encrypt issuers for cert-manager** - update them to use your email
```bash
# Replace your-email@example.com with your actual email address
kubectl apply --namespace keycloak --context ${KUBE_CONTEXT} -f - <<EOF
apiVersion: cert-manager.io/v1
kind: Issuer
metadata:
  name: letsencrypt-staging
spec:
  acme:
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    email: peter.muir@solo.io  # ⚠️ UPDATE THIS
    # The ACME certificate profile
    profile: tlsserver
    # Name of a secret used to store the ACME account private key
    privateKeySecretRef:
      name: letsencrypt-staging
    # Enable the HTTP-01 challenge provider
    solvers:
      - http01:
          ingress:
            ingressClassName: nginx

---

apiVersion: cert-manager.io/v1
kind: Issuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    # The ACME server URL
    server: https://acme-v02.api.letsencrypt.org/directory
    # Email address used for ACME registration
    email: peter.muir@solo.io  # ⚠️ UPDATE THIS
    # The ACME certificate profile
    profile: tlsserver
    # Name of a secret used to store the ACME account private key
    privateKeySecretRef:
      name: letsencrypt-prod
    # Enable the HTTP-01 challenge provider
    solvers:
      - http01:
          ingress:
            ingressClassName: nginx
EOF
```

6. Deploy Keycloak
```bash
# Apply the Keycloak resources (with password and hostname templating)
envsubst < keycloak/deployment.yaml | kubectl --context=$KUBE_CONTEXT apply -f -
kubectl --context=$KUBE_CONTEXT apply -f keycloak/service.yaml
envsubst < keycloak/ingress.yaml | kubectl --context=$KUBE_CONTEXT apply -f -
```

8. **Wait for Keycloak to be ready and get ingress IP**:

```bash
# Wait for Keycloak to be ready
echo "Waiting for Keycloak to be ready..."
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=keycloak --timeout=600s -n keycloak --context=$KUBE_CONTEXT

# Get the ingress IP
kubectl get ingress --namespace=keycloak --kube-context=$KUBE_CONTEXT
echo "✅ Keycloak is ready"
```

9. **Verify DNS record creation**

> **✅ Automatic**: External DNS will automatically create the A record for `${KEYCLOAK_HOSTNAME}`

External DNS will automatically create the DNS A record when the Keycloak ingress is ready. Verify the DNS record was created:

```bash
# Wait for External DNS to create the record (usually 1-2 minutes)
echo "Waiting for External DNS to create DNS record for ${KEYCLOAK_HOSTNAME}..."
sleep 120

# Verify DNS record was created
echo "Verifying DNS record..."
nslookup ${KEYCLOAK_HOSTNAME}

# Test HTTPS access
echo "Testing HTTPS access..."
curl -I https://${KEYCLOAK_HOSTNAME}
```

> **Note**: If the DNS lookup fails, wait a few more minutes for propagation. External DNS typically creates records within 1-5 minutes.

## Install Agentgateway Gateway CRDs

Agentgateway CRDs provide the custom resource definitions needed for advanced traffic management and routing capabilities.

Install Agentgateway CRDs on cluster:

```bash
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.4.0/standard-install.yaml
```

```bash
# Install on management cluster
helm upgrade --install enterprise-agentgateway-crds oci://us-docker.pkg.dev/solo-public/enterprise-agentgateway/charts/enterprise-agentgateway-crds \
    --create-namespace \
    --namespace agentgateway-system \
    --version 2.1.0 \
    --kube-context ${KUBE_CONTEXT}
```

## Install Enterprise Agentgateway 2.1

> **⏱️ Duration**: ~5-10 minutes
### Prerequisites

Ensure you have your license keys set in your environment:
```bash
# Verify license keys are set
echo "AGENTGATEWAY_LICENSE_KEY: ${AGENTGATEWAY_LICENSE_KEY:0:10}..."
```

#### Step: Install agentgateway

```bash
# Install agentgateway
helm upgrade -i enterprise-agentgateway oci://us-docker.pkg.dev/solo-public/enterprise-agentgateway/charts/enterprise-agentgateway \
  --namespace agentgateway-system \
  --version 2.1.0 \
  --kube-context ${KUBE_CONTEXT} \
  --set agentgateway.enabled=true \
  --set licensing.licenseKey=$AGENTGATEWAY_LICENSE_KEY \
  --set image.pullPolicy=Always \
  --set tokenExchange.enabled=true \
  --set tokenExchange.issuer=enterprise-agentgateway.agentgateway-system.svc.cluster.local:7777 \
  --set tokenExchange.tokenExpiration=24h \
  --set tokenExchange.oidc.secretName=elicitation-oidc \
  --set tokenExchange.subjectValidator.validatorType=remote \
  --set tokenExchange.subjectValidator.remoteConfig.url="https://keycloak.a.agentgateway-enterprise-demo.io/realms/demo/protocol/openid-connect/certs" \
  --set tokenExchange.subjectValidator.validatorType=remote \
  --set tokenExchange.actorValidator.validatorType=k8s \
  --wait
```

### Verification

Verify the EnterpriseAgentgateway control plane is running:

```bash
# Check that the enterprise-agentgateway control plane is running
kubectl get pods -n agentgateway-system --context ${KUBE_CONTEXT}

# Expected output:
# NAME                            READY   STATUS    RESTARTS   AGE
# enterprise-agentgateway-5495d98459-46dpk   1/1     Running   0          19s
```

1. Create the OIDC secret

Create the Kubernetes secret from the `$OIDC_SECRET` environment variable:

```bash
kubectl create secret generic ui-backend-oidc-secret \
  --namespace agentgateway-system \
  --context ${KUBE_CONTEXT} \
  --from-literal=clientSecret="${OIDC_SECRET}" \
  --dry-run=client -o yaml | kubectl apply -f -
```

2. Install management components

```
helm upgrade --install enteprise-agentgateway-management oci://us-docker.pkg.dev/solo-public/solo-enterprise-helm/charts/management \
--version 0.3.2 \
--create-namespace \
--set cluster=mgmt-cluster \
--namespace agentgateway-system \
--set cluster=agentgateway-cluster \
--set oidc.issuer=https://${KEYCLOAK_HOSTNAME}/realms/demo \
--set ui.frontend.uiBackendHost=https://${API_HOSTNAME} \
--set products.agentgateway.enabled=true \
--kube-context ${KUBE_CONTEXT}
```

3. Add the lets-encrypt issuers for cert-manager - update them to use your email

```bash
kubectl apply --namespace agentgateway-system --context ${KUBE_CONTEXT} -f - <<EOF
apiVersion: cert-manager.io/v1
kind: Issuer
metadata:
  name: letsencrypt-staging
spec:
  acme:
    # The ACME server URL
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    # Email address used for ACME registration
    email: peter.muir@solo.io
    # The ACME certificate profile
    profile: tlsserver
    # Name of a secret used to store the ACME account private key
    privateKeySecretRef:
      name: letsencrypt-staging
    # Enable the HTTP-01 challenge provider
    solvers:
      - http01:
          ingress:
            ingressClassName: nginx
---
apiVersion: cert-manager.io/v1
kind: Issuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    # The ACME server URL
    server: https://acme-v02.api.letsencrypt.org/directory
    # Email address used for ACME registration
    email: peter.muir@solo.io  # ⚠️ UPDATE THIS
    # The ACME certificate profile
    profile: tlsserver
    # Name of a secret used to store the ACME account private key
    privateKeySecretRef:
      name: letsencrypt-prod
    # Enable the HTTP-01 challenge provider
    solvers:
      - http01:
          ingress:
            ingressClassName: nginx
EOF
```

4. Add ingress

```
kubectl apply --namespace agentgateway-system --context ${KUBE_CONTEXT} -f - <<EOF
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: agentgateway-enterprise-management
  namespace: agentgateway-system
  annotations:
    nginx.ingress.kubernetes.io/ssl-redirect: "true"
    nginx.ingress.kubernetes.io/force-ssl-redirect: "true"
    cert-manager.io/issuer: letsencrypt-prod
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - ${UI_HOSTNAME}
    - ${API_HOSTNAME}
    secretName: agentgateway-enterprise-management-tls
  rules:
  - host: ${UI_HOSTNAME}
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: solo-enterprise-ui
            port:
              number: 80
  - host: ${API_HOSTNAME}
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: solo-enterprise-ui
            port:
              number: 8090
EOF
```


## Appendix

* Use the resources in misc/dns-certs-ingress to validate that external dns, cert-manager and ingress is working
