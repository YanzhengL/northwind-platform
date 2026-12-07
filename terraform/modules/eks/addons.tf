# Add-ons the nodes need in order to become Ready, so they are created before the node group.
# DaemonSets: with no nodes yet they report ACTIVE and schedule as each node joins.
# coredns is a Deployment and needs running nodes, so it is created after the node group.
locals {
  addons_before_nodes = {
    # Pod networking: nodes stay NotReady without it. Network policy enforcement is built in and free (Week 3).
    "vpc-cni" = {
      version              = var.addon_versions.vpc_cni
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
    }
    # Service routing (iptables rules) on every node.
    "kube-proxy" = {
      version              = var.addon_versions.kube_proxy
      configuration_values = null
    }
    # Hands Pod Identity credentials to pods; present before any workload pod asks for them.
    "eks-pod-identity-agent" = {
      version              = var.addon_versions.pod_identity_agent
      configuration_values = null
    }
  }
}

resource "aws_eks_addon" "before_nodes" {
  for_each = local.addons_before_nodes

  cluster_name         = aws_eks_cluster.this.name
  addon_name           = each.key
  addon_version        = each.value.version
  configuration_values = each.value.configuration_values

  # Terraform owns these from the cluster's creation (bootstrap_self_managed_addons = false), so there is nothing to preserve.
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
}
