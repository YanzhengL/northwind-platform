# Partition-aware ARNs instead of literal "arn:aws:..." strings (CLAUDE.md §3).
data "aws_partition" "current" {}

# Only the EKS service may assume this role; it manages the control plane's ENIs and security groups.
data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"] # TagSession: EKS passes session tags when it assumes the role.

    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "${var.cluster_name}-cluster"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
}

# AWS-managed and kept current by AWS. No KMS permissions are needed here: EKS creates a grant
# on the key with the caller's credentials at create time, and the key policy lets IAM decide.
resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}
