#!/usr/bin/env bash

#manage CourseReady infrastructure
#deployment workflow adapted from Week 13 CICD

set -euo pipefail

#check the selected operation
case "$OPERATION:${CONFIRMATION:-}" in
  plan:|deploy:DEPLOY|destroy:DESTROY) ;;
  *) echo "Check the selected operation and confirmation."; exit 1 ;;
esac

#check required configuration
: "${STATE_BUCKET:?Missing S3 bucket}"
: "${TF_VAR_demo_ip:?Missing demo IP}"
: "${AWS_ACCESS_KEY_ID:?Missing AWS access key}"
: "${AWS_SECRET_ACCESS_KEY:?Missing AWS secret key}"
: "${AWS_SESSION_TOKEN:?Missing AWS session token}"

export TF_VAR_region="$AWS_DEFAULT_REGION"
export TF_IN_AUTOMATION=true

#check the AWS account and state bucket
account=$(aws sts get-caller-identity --query Account --output text)

aws s3api head-bucket \
  --bucket "$STATE_BUCKET" \
  --expected-bucket-owner "$account"

#initialise Terraform
terraform init \
  -input=false \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config="region=$AWS_DEFAULT_REGION"

#destroy infrastructure when requested
if [[ "$OPERATION" == destroy ]]; then
  export TF_VAR_frontend_sha=0000000000000000000000000000000000000000
  export TF_VAR_backend_sha="$TF_VAR_frontend_sha"

  terraform plan -destroy -input=false -out=remove.tfplan

  terraform apply -input=false remove.tfplan

  exit 0
fi

#retrieve the latest application commits
revision() {
  git ls-remote --exit-code \
    "https://github.com/DannyPost/CloudAppDev_CADProject_$1.git" \
    refs/heads/main | cut -f1
}

TF_VAR_frontend_sha=$(revision Frontend)
TF_VAR_backend_sha=$(revision Backend)

export TF_VAR_frontend_sha TF_VAR_backend_sha

echo "Frontend $TF_VAR_frontend_sha"
echo "Backend $TF_VAR_backend_sha"

#create the Terraform execution plan
terraform plan -input=false -out=demo.tfplan

if [[ "$OPERATION" == plan ]]; then
  exit 0
fi

#prevent accidental replacement of the database server
terraform show -json demo.tfplan | python3 -c '
import json,sys
for resource in json.load(sys.stdin).get("resource_changes", []):
    if "delete" in resource["change"]["actions"]:
        sys.exit("Replacement blocked. Save any needed data before using destroy.")
'

#apply infrastructure changes
terraform apply -input=false demo.tfplan

instance=$(terraform output -raw instance_id)
url=$(terraform output -raw url)

echo "Demo URL $url"
echo "Checking EC2 startup."

#wait for the application installation
for attempt in $(seq 1 60); do

  log=$(aws ec2 get-console-output \
    --latest \
    --instance-id "$instance" \
    --query Output \
    --output text)

  if grep -q 'COURSEREADY_FAILED' <<<"$log"; then
    echo "Installation failed. Check EC2 system logs."
    exit 1
  fi

  if grep -q 'COURSEREADY_READY' <<<"$log"; then
    grep 'COURSEREADY_READY' <<<"$log" | tail -1

    echo "CourseReady demo $url" >> "$GITHUB_STEP_SUMMARY"

    exit 0
  fi

  sleep 15
done

echo "Startup could not be verified. Check EC2 system logs."
exit 1