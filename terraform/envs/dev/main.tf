locals {
  # One source for the cluster name: the VPC's subnet discovery tag and the cluster must match exactly.
  cluster_name = "nw-${var.env}-eks"
}

# In envs/dev, so `make down` destroys the network after every session.
module "vpc" {
  source = "../../modules/vpc"

  # Built from var.env, so resource names and the env tag can't disagree.
  name               = "nw-${var.env}"
  cidr_block         = var.vpc_cidr
  single_nat_gateway = var.single_nat_gateway

  cluster_name = local.cluster_name
}

# Looked up, not hard-coded: IAM Identity Center generates the role's hash suffix, and it changes
# if the permission set is re-provisioned.
data "aws_iam_roles" "admin" {
  name_regex  = "AWSReservedSSO_NwAdmin_.*"
  path_prefix = "/aws-reserved/sso.amazonaws.com/"
}

# Same stack as the VPC, so `make down` destroys the cluster with the network (ADR 0050).
module "eks" {
  source = "../../modules/eks"

  cluster_name = local.cluster_name

  # Committed, not in tfvars, so an upgrade is a reviewed PR diff. Newest in standard support
  # on 2026-12-04 (until 2027-12-01); re-check before that date.
  kubernetes_version = "1.37"

  private_subnet_ids  = module.vpc.private_subnet_ids
  public_access_cidrs = var.public_access_cidrs
  kms_key_arn         = aws_kms_key.eks.arn

  # one(): two matching roles fail the plan instead of one being picked silently. The ARN keeps its
  # path: access entries accept it (only aws-auth didn't).
  admin_principal_arn = one(data.aws_iam_roles.admin.arns)

  # Defaults for Kubernetes 1.37 on 2026-12-07 (aws eks describe-addon-versions). Bump them with the cluster version.
  addon_versions = {
    vpc_cni            = "v1.22.4-eksbuild.14"
    kube_proxy         = "v1.37.0-eksbuild.39"
    coredns            = "v1.14.7-eksbuild.35"
    pod_identity_agent = "v1.4.1-eksbuild.3"
  }

  # Two small on-demand nodes for add-ons and, from Day 6, Karpenter's controller: about $0.09/h.
  system_nodes = {
    instance_types = ["t3.medium"]
    size           = 2
    disk_size_gib  = 20
  }

  # Committed, not in tfvars: a design choice reviewed in PRs. Clusters live for one session.
  log_retention_days = 3
}
