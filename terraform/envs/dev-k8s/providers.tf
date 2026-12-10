provider "aws" {
  region = var.region

  # Explicit member-account profile, because the backend uses the management one (ADR 0040).
  profile = var.aws_profile

  # A valid login to the wrong account would otherwise read a cluster there; this stops before plan.
  allowed_account_ids = [var.account_id]

  # Set per stack so no resource can miss a mandatory tag (Checkov CKV2_NW_1).
  default_tags {
    tags = {
      team    = var.team
      env     = var.env
      service = var.service
      owner   = var.owner
    }
  }
}

locals {
  # Must match local.cluster_name in envs/dev: the name is the only link between the two stacks.
  cluster_name = "nw-${var.env}-eks"
}

# Looked up by name, not terraform_remote_state, so this stack needs no access to envs/dev's state (ADR 0050).
# If envs/dev is down, the plan fails here with "not found" instead of a helm connection error.
data "aws_eks_cluster" "this" {
  name = local.cluster_name
}

provider "helm" {
  kubernetes = {
    host = data.aws_eks_cluster.this.endpoint
    # The EKS API returns the CA base64-encoded, but the provider expects PEM.
    cluster_ca_certificate = base64decode(data.aws_eks_cluster.this.certificate_authority[0].data)

    # exec, not a token data source: a fresh token per run, and none is stored in state.
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1" # the version aws eks get-token returns
      command     = "aws"
      # Profile is explicit because this is a separate process: it doesn't inherit the aws provider's settings.
      args = [
        "eks", "get-token",
        "--cluster-name", local.cluster_name,
        "--profile", var.aws_profile,
        "--region", var.region,
      ]
    }
  }
}
