# Created before the cluster (Step 3 adds depends_on), so EKS writes into this group
# instead of creating its own with no expiry that `make down` would leave behind.
resource "aws_cloudwatch_log_group" "cluster" {
  #checkov:skip=CKV_AWS_158:Short-lived dev control plane logs; CloudWatch encrypts at rest by default, a KMS key per log group adds cost and a key policy for the Logs service.
  #checkov:skip=CKV_AWS_338:Cluster lives for one session; retention is a caller input, so prod can set a year without changing the module.
  # EKS writes to this exact path; any other name and EKS creates a second group.
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
}
