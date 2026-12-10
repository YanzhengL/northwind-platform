# By Name tag, the same loose link as the cluster lookup in providers.tf: no access to envs/dev's state (ADR 0050).
data "aws_vpc" "this" {
  tags = { Name = "nw-${var.env}-vpc" }
}

# Terraform, not Argo CD, installs this: it's needed before any Ingress works, Argo CD's own included.
# Its IAM role and Pod Identity association are in envs/dev/lb_controller.tf and exist before this stack runs.
resource "helm_release" "lb_controller" {
  name       = "aws-load-balancer-controller"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  namespace  = "kube-system" # must equal the namespace in the Pod Identity association

  # Chart 3.7.1 installs controller v3.7.1. Bump it together with the IAM policy in envs/dev,
  # or the controller may call APIs its role doesn't allow.
  version = "3.7.1"

  # yamlencode, not set: one readable block, and numbers and strings keep their types.
  values = [yamlencode({
    clusterName = local.cluster_name

    # Passed in because the controller can't discover them: the node hop limit of 1 blocks
    # pods from instance metadata (modules/eks/nodes.tf).
    region = var.region
    vpcId  = data.aws_vpc.this.id

    serviceAccount = {
      # Must equal service_account in the Pod Identity association, or the pods get no AWS credentials.
      name = "aws-load-balancer-controller"
    }

    # The controller creates ALBs outside Terraform, so the provider's default_tags never reach them.
    # env only: these override Ingress tags, so adding team or service here would stop a team setting its own.
    defaultTags = {
      env = var.env
    }

    # The chart sets none. Requests reserve room on the two small system nodes; limits contain a leak.
    resources = {
      requests = { cpu = "100m", memory = "128Mi" }
      limits   = { cpu = "200m", memory = "256Mi" }
    }
  })]
}
