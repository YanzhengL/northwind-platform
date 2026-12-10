# AWS Load Balancer Controller: IAM side. Lives in envs/dev (not dev-k8s) because it's
# pure AWS, so CI can plan it (ADR 0050). The Helm release is in envs/dev-k8s.

# Upstream policy, pinned to the release the chart installs; bump both together.
locals {
  lb_controller_version = "v3.7.1"
}

resource "aws_iam_policy" "lb_controller" {
  #checkov:skip=CKV_AWS_355:Upstream policy, pinned to release v3.7.1; Describe* calls cannot be resource-scoped
  #checkov:skip=CKV_AWS_290:Upstream policy, pinned to release v3.7.1; writes limited by elbv2.k8s.aws/cluster tag conditions
  name        = "nw-${var.env}-lb-controller"
  description = "AWS Load Balancer Controller ${local.lb_controller_version} for ${local.cluster_name}"
  # File, not inline HCL, so a version bump is a one-file diff against upstream.
  policy = file("${path.module}/policies/aws-load-balancer-controller.json")
}

# Only EKS Pod Identity can assume this role; the association below picks which pods.
data "aws_iam_policy_document" "lb_controller_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole", "sts:TagSession"] # TagSession: Pod Identity adds cluster/namespace/SA session tags
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    # Confused-deputy guard: only Pod Identity acting for this account.
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "lb_controller" {
  name               = "nw-${var.env}-lb-controller"
  assume_role_policy = data.aws_iam_policy_document.lb_controller_trust.json
}

resource "aws_iam_role_policy_attachment" "lb_controller" {
  role       = aws_iam_role.lb_controller.name
  policy_arn = aws_iam_policy.lb_controller.arn
}

# Links cluster + namespace + service account to the role. Created before the Helm
# release, so the controller's first pod already gets credentials.
resource "aws_eks_pod_identity_association" "lb_controller" {
  cluster_name    = module.eks.cluster_name # module output, not the local: waits for the cluster to exist
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller" # must equal serviceAccount.name in the chart values
  role_arn        = aws_iam_role.lb_controller.arn
}
