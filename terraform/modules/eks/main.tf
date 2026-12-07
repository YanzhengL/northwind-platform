# Created before the cluster (Step 3 adds depends_on), so EKS writes into this group
# instead of creating its own with no expiry that `make down` would leave behind.
resource "aws_cloudwatch_log_group" "cluster" {
  #checkov:skip=CKV_AWS_158:Short-lived dev control plane logs; CloudWatch encrypts at rest by default, a KMS key per log group adds cost and a key policy for the Logs service.
  #checkov:skip=CKV_AWS_338:Cluster lives for one session; retention is a caller input, so prod can set a year without changing the module.
  # EKS writes to this exact path; any other name and EKS creates a second group.
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
}

resource "aws_eks_cluster" "this" {
  #checkov:skip=CKV_AWS_39:Public endpoint is limited to the operator's /32 and the private endpoint is on; a private-only endpoint needs a VPN or bastion (always-on cost) for one operator in dev.
  #checkov:skip=CKV_AWS_339:Checkov 3.3.29's version list predates 1.37, which AWS lists in standard support until 2027-12-01; upgrade_policy STANDARD is the guard against running out of support.
  #checkov:skip=CKV_AWS_38:Checkov can't resolve the variable; public_access_cidrs is validated to reject 0.0.0.0/0 and an empty list.
  #checkov:skip=CKV_AWS_37:Only api and audit logs, for cost; they cover who did what. Prod can add the other types.
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  # Without this, a cluster whose version leaves standard support moves to extended support automatically, at 6x the hourly price.
  upgrade_policy {
    support_type = "STANDARD"
  }

  vpc_config {
    subnet_ids              = var.private_subnet_ids
    endpoint_private_access = true # Nodes reach the API server inside the VPC, never over the internet.
    endpoint_public_access  = true # The operator's laptop; no VPN or bastion in dev (ADR 0050).
    public_access_cidrs     = var.public_access_cidrs
  }

  access_config {
    authentication_mode = "API" # Access entries only: no aws-auth ConfigMap to drift or lock you out.
    # Forces replacement if changed. False so the admin entry is created explicitly in Terraform (step 4), not implicitly by EKS.
    bootstrap_cluster_creator_admin_permissions = false
  }

  encryption_config {
    provider {
      key_arn = var.kms_key_arn
    }
    resources = ["secrets"] # The only resource type EKS envelope-encrypts.
  }

  enabled_cluster_log_types = ["api", "audit"]

  # Forces replacement if changed. False so the managed add-ons (step 5) own vpc-cni, kube-proxy and coredns from the start.
  bootstrap_self_managed_addons = false

  depends_on = [
    # Must exist first, or EKS creates the group itself with no expiry.
    aws_cloudwatch_log_group.cluster,
    # Not implied by role_arn: without it, destroy can detach the policy before the cluster is gone,
    # and EKS can no longer clean up its ENIs and security groups.
    aws_iam_role_policy_attachment.cluster,
  ]
}
