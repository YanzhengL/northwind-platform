# The cluster runs in API mode with no implicit creator admin, so this entry is the only way a human gets in.
# No entry for the CI apply role: CI never talks to the cluster (ADR 0050).
resource "aws_eks_access_entry" "admin" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = var.admin_principal_arn
  type          = "STANDARD" # For IAM users and roles; the node role's entry is created by EKS for the managed node group.
}

# The entry only authenticates the role to Kubernetes; this association is what authorises it.
resource "aws_eks_access_policy_association" "admin" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = var.admin_principal_arn
  # An EKS access policy (eks::aws), not an IAM policy: it maps to Kubernetes permissions, not AWS ones.
  policy_arn = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster" # Whole cluster; "namespace" scope is what a tenant role would get.
  }

  # Both resources only share principal_arn, so nothing else orders them; an association without its entry fails.
  depends_on = [aws_eks_access_entry.admin]
}
