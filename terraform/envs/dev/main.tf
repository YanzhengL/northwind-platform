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

# Same stack as the VPC, so `make down` destroys the cluster with the network (ADR 0050).
module "eks" {
  source = "../../modules/eks"

  cluster_name = local.cluster_name

  # Committed, not in tfvars: a design choice reviewed in PRs. Clusters live for one session.
  log_retention_days = 3
}
