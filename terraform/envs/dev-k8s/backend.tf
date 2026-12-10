# Platform components only (the AWS Load Balancer Controller first). Apps never go here: they
# come through Argo CD from gitops/.
#
# Separate state from envs/dev, because the helm provider needs a reachable cluster and CI has
# none (ADR 0050). Applied after envs/dev and destroyed before it.
#
# Same bucket and management profile as envs/dev (ADR 0040), only the key differs. Bucket name
# and profile are supplied at init time, so the account ID stays out of git:
#
#   cp ../dev/backend.s3.tfbackend .
#   terraform init -backend-config=backend.s3.tfbackend
#
terraform {
  backend "s3" {
    key          = "envs/dev-k8s/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true # S3-native locking (Terraform >= 1.11), no DynamoDB table
  }
}
