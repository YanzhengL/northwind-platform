# Instances launched by a managed node group don't inherit the provider's default_tags, so they are
# copied here; without them, node cost is missing from the team/env/service/owner reports.
data "aws_default_tags" "current" {}

resource "aws_launch_template" "system" {
  name                   = "${var.cluster_name}-system"
  update_default_version = true # The node group follows latest_version, so a change here rolls the nodes.

  # No image_id or user_data: EKS picks the AL2023 AMI for the cluster version and writes the bootstrap config.

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required" # IMDSv2 only: a token from a PUT, which SSRF through a GET can't get.
    # A pod's traffic takes one extra hop, so with a limit of 1 ordinary pods can't reach IMDS
    # and borrow the node role. Host-network pods (CNI, Pod Identity agent) still can.
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda" # The AL2023 AMI's root device.

    ebs {
      volume_size           = var.system_nodes.disk_size_gib
      volume_type           = "gp3" # Cheaper than gp2 with a fixed 3,000 IOPS baseline.
      encrypted             = true
      delete_on_termination = true # Nothing on a node's disk outlives the node; make down leaves no volumes.
    }
  }

  dynamic "tag_specifications" {
    for_each = ["instance", "volume", "network-interface"]

    content {
      resource_type = tag_specifications.value
      tags          = merge(data.aws_default_tags.current.tags, { Name = "${var.cluster_name}-system" })
    }
  }
}

resource "aws_eks_node_group" "system" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.cluster_name}-system"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.private_subnet_ids
  # Follows the cluster, so a control plane upgrade is followed by a node upgrade in the same apply.
  version = aws_eks_cluster.this.version

  ami_type       = "AL2023_x86_64_STANDARD"
  instance_types = var.system_nodes.instance_types
  capacity_type  = "ON_DEMAND" # System pods and Karpenter's controller must not be reclaimed like spot.

  scaling_config {
    desired_size = var.system_nodes.size
    min_size     = var.system_nodes.size
    max_size     = var.system_nodes.size
  }

  update_config {
    max_unavailable = 1 # Replace one node at a time, so the other keeps the system pods running.
  }

  # Day 6 pins Karpenter's controller to these nodes, so it never runs on capacity it manages itself.
  labels = {
    role = "system"
  }

  launch_template {
    id      = aws_launch_template.system.id
    version = aws_launch_template.system.latest_version
  }

  depends_on = [
    # vpc-cni, kube-proxy and the Pod Identity agent, so nodes can become Ready as they join.
    aws_eks_addon.before_nodes,
    # Not implied by node_role_arn: without it, destroy can detach the policies while nodes still
    # need them to leave the cluster cleanly.
    aws_iam_role_policy_attachment.node,
  ]
}
