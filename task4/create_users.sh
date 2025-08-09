#!/bin/bash

# Create Kubernetes users with certificates and kubeconfig files
# Requires: OpenSSL, kubectl, and cluster admin access

set -e  # Exit on error

# Cluster details (update these for your cluster)
CLUSTER_NAME="your-cluster-name"
CLUSTER_ENDPOINT="https://your-cluster-api-endpoint:6443"
CA_CERT_PATH="/etc/kubernetes/pki/ca.crt"  # Path to your cluster's CA cert

# Output directory
OUTPUT_DIR="./kube-users"
mkdir -p "$OUTPUT_DIR"

create_user() {
  local USERNAME=$1
  local GROUPS=$2
  
  echo "Creating user: $USERNAME"
  
  # Generate private key
  openssl genrsa -out "$OUTPUT_DIR/$USERNAME.key" 2048
  
  # Create CSR config
  cat > "$OUTPUT_DIR/$USERNAME.csr.conf" <<EOF
[req]
req_extensions = v3_req
distinguished_name = req_distinguished_name
[req_distinguished_name]
[ v3_req ]
basicConstraints = CA:FALSE
keyUsage = nonRepudiation, digitalSignature, keyEncipherment
extendedKeyUsage = clientAuth
EOF

  # Generate CSR
  openssl req -new -key "$OUTPUT_DIR/$USERNAME.key" \
    -out "$OUTPUT_DIR/$USERNAME.csr" \
    -subj "/CN=$USERNAME/O=$GROUPS" \
    -config "$OUTPUT_DIR/$USERNAME.csr.conf"

  # Create Kubernetes CSR object
  cat <<EOF | kubectl apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: $USERNAME-csr
spec:
  signerName: kubernetes.io/kube-apiserver-client
  groups:
  - system:authenticated
  request: $(cat "$OUTPUT_DIR/$USERNAME.csr" | base64 | tr -d '\n')
  usages:
  - client auth
EOF

  # Approve CSR
  kubectl certificate approve $USERNAME-csr

  # Get signed certificate
  kubectl get csr $USERNAME-csr -o jsonpath='{.status.certificate}' | base64 -d > "$OUTPUT_DIR/$USERNAME.crt"

  # Create kubeconfig
  kubectl config set-cluster $CLUSTER_NAME \
    --certificate-authority=$CA_CERT_PATH \
    --embed-certs=true \
    --server=$CLUSTER_ENDPOINT \
    --kubeconfig="$OUTPUT_DIR/$USERNAME.kubeconfig"

  kubectl config set-credentials $USERNAME \
    --client-certificate="$OUTPUT_DIR/$USERNAME.crt" \
    --client-key="$OUTPUT_DIR/$USERNAME.key" \
    --embed-certs=true \
    --kubeconfig="$OUTPUT_DIR/$USERNAME.kubeconfig"

  kubectl config set-context $USERNAME-context \
    --cluster=$CLUSTER_NAME \
    --user=$USERNAME \
    --kubeconfig="$OUTPUT_DIR/$USERNAME.kubeconfig"

  kubectl config use-context $USERNAME-context \
    --kubeconfig="$OUTPUT_DIR/$USERNAME.kubeconfig"

  # Cleanup
  kubectl delete csr $USERNAME-csr
  rm "$OUTPUT_DIR/$USERNAME.csr" "$OUTPUT_DIR/$USERNAME.csr.conf"
}

# Create users with group assignments
create_user "sadmin" "superadmins"
create_user "kadmin" "cluster-admins"
create_user "devops" "devops-engineers"

echo -e "\nUser creation complete. Kubeconfig files:"
ls -1 $OUTPUT_DIR/*.kubeconfig

echo -e "\nDistribute kubeconfig files securely to users."