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

# For the aws:SourceAccount condition on the Pod Identity trust below.
data "aws_caller_identity" "current" {}

# ---------- Node role: join the cluster and pull images, nothing for workloads ----------

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.cluster_name}-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

# No AmazonEKS_CNI_Policy here: the VPC CNI gets it through Pod Identity (ADR 0051), so a pod that
# reaches the node role's credentials can't change the VPC's network interfaces.
resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",          # kubelet: describe the cluster, register the node
    "AmazonEC2ContainerRegistryPullOnly", # kubelet pulls images before any pod credentials exist
  ])

  role       = aws_iam_role.node.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/${each.key}"
}

# ---------- VPC CNI role, through Pod Identity (ADR 0051) ----------

data "aws_iam_policy_document" "vpc_cni_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"] # TagSession: Pod Identity adds cluster, namespace and ServiceAccount tags.

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }

    # Confused-deputy guard: only Pod Identity acting for this account can assume the role.
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "vpc_cni" {
  name               = "${var.cluster_name}-vpc-cni"
  assume_role_policy = data.aws_iam_policy_document.vpc_cni_assume.json
}

# AWS's recommended policy for the add-on (aws eks describe-addon-configuration): ENI and IP management.
resource "aws_iam_role_policy_attachment" "vpc_cni" {
  role       = aws_iam_role.vpc_cni.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKS_CNI_Policy"
}
