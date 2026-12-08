# Add-ons the nodes need in order to become Ready, so they are created before the node group.
# DaemonSets: with no nodes yet they report ACTIVE and schedule as each node joins.
# coredns is a Deployment and needs running nodes, so it is created after the node group.
locals {
  addons_before_nodes = {
    # Pod networking: nodes stay NotReady without it. Network policy enforcement is built in and free (Week 3).
    "vpc-cni" = {
      version              = var.addon_versions.vpc_cni
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
      # Its AWS permissions come through Pod Identity, not the node role (ADR 0051).
      pod_identity = { role_arn = aws_iam_role.vpc_cni.arn, service_account = "aws-node" }
    }
    # Service routing (iptables rules) on every node.
    "kube-proxy" = {
      version              = var.addon_versions.kube_proxy
      configuration_values = null
      pod_identity         = null # Needs no AWS permissions.
    }
    # Hands Pod Identity credentials to pods; present before any workload pod asks for them.
    "eks-pod-identity-agent" = {
      version              = var.addon_versions.pod_identity_agent
      configuration_values = null
      pod_identity         = null # Needs no AWS permissions.
    }
  }
}

resource "aws_eks_addon" "before_nodes" {
  for_each = local.addons_before_nodes

  cluster_name         = aws_eks_cluster.this.name
  addon_name           = each.key
  addon_version        = each.value.version
  configuration_values = each.value.configuration_values

  # Created with the add-on, so aws-node has credentials from its first start.
  dynamic "pod_identity_association" {
    for_each = each.value.pod_identity == null ? [] : [each.value.pod_identity]

    content {
      role_arn        = pod_identity_association.value.role_arn
      service_account = pod_identity_association.value.service_account
    }
  }

  # Terraform owns these from the cluster's creation (bootstrap_self_managed_addons = false), so there is nothing to preserve.
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # Not implied by role_arn: on destroy, the CNI keeps its permissions until the add-on is gone.
  depends_on = [aws_iam_role_policy_attachment.vpc_cni]
}

# A Deployment, not a DaemonSet: with no nodes it stays degraded until Terraform times out,
# so it waits for the node group.
resource "aws_eks_addon" "coredns" {
  cluster_name  = aws_eks_cluster.this.name
  addon_name    = "coredns"
  addon_version = var.addon_versions.coredns

  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.system]
}
