# Account ID and partition come from data sources: no literal ARNs (CLAUDE.md §3).
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# Per-session key, owned by the stack rather than the module (ADR 0050).
resource "aws_kms_key" "eks" {
  # Built from the cluster name, so the key is identifiable in the console after its cluster is gone.
  description             = "Encrypts Kubernetes Secrets in ${local.cluster_name}"
  enable_key_rotation     = true
  deletion_window_in_days = 7 # Minimum window: per-session keys clear sooner; nothing is billed while pending.

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "EnableRootAccountPermissions"
      Effect    = "Allow"
      Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })
}

resource "aws_kms_alias" "eks" {
  # Aliases are deleted at once on destroy (unlike the key), so every session reuses this name.
  name          = "alias/${local.cluster_name}"
  target_key_id = aws_kms_key.eks.id
}
