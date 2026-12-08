variable "cluster_name" {
  description = "EKS cluster name, in the form nw-<env>-eks (e.g. nw-dev-eks). The caller passes the same value to the VPC module's subnet discovery tag."
  type        = string

  # One source for the name (ADR 0050); the regex enforces the nw-<env>-<component> naming convention (CLAUDE.md §3).
  validation {
    condition     = can(regex("^nw-[a-z]+-eks$", var.cluster_name))
    error_message = "cluster_name must look like nw-<env>-eks, e.g. nw-dev-eks."
  }
}

variable "log_retention_days" {
  description = "Days to keep control plane logs (api, audit) in CloudWatch. Short in dev: clusters live for one session."
  type        = number

  # CloudWatch accepts only fixed values; checking here fails at plan instead of at apply.
  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a value CloudWatch Logs accepts, e.g. 1, 3, 7 or 30."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes minor version for the control plane, e.g. 1.37. Pick one in standard support."
  type        = string

  # EKS takes a minor version only; a patch version (1.37.2) would fail at apply, so catch it at plan.
  validation {
    condition     = can(regex("^1\\.[0-9]+$", var.kubernetes_version))
    error_message = "kubernetes_version must be a minor version such as 1.37, without a patch number."
  }
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for the control plane ENIs and the nodes. Nodes are never in public subnets."
  type        = list(string)

  # EKS rejects a cluster whose subnets don't span at least two AZs.
  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "private_subnet_ids needs at least two subnets, in different AZs."
  }
}

variable "public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint, e.g. the operator's current IP as a /32."
  type        = list(string)
  sensitive   = true # A personal IP: keep it out of plan output and CI logs.

  # An empty list makes EKS fall back to 0.0.0.0/0, so an omitted value would silently open the endpoint.
  validation {
    condition     = length(var.public_access_cidrs) > 0 && alltrue([for c in var.public_access_cidrs : can(cidrhost(c, 0)) && c != "0.0.0.0/0"])
    error_message = "public_access_cidrs needs at least one valid CIDR, and 0.0.0.0/0 is not allowed."
  }
}

variable "kms_key_arn" {
  description = "ARN of the KMS key that envelope-encrypts Kubernetes Secrets. The caller owns its lifecycle (ADR 0050)."
  type        = string

  # EKS needs the full ARN, not a key ID or alias; changing it later forces a new cluster, so fail early.
  validation {
    condition     = can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "admin_principal_arn" {
  description = "IAM role ARN (with its path, if any) that gets cluster-admin through an access entry, e.g. the operator's SSO admin role."
  type        = string

  # Also catches null: the caller's one() returns null when no SSO role matches, and the plan should say so here.
  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/", var.admin_principal_arn))
    error_message = "admin_principal_arn must be an IAM role ARN (arn:aws:iam::<account>:role/...). Null means no SSO admin role was found in the account."
  }
}

variable "addon_versions" {
  description = "Pinned versions of the EKS managed add-ons, e.g. v1.22.4-eksbuild.14. Look up the default for the cluster's Kubernetes version with aws eks describe-addon-versions."
  type = object({
    vpc_cni            = string
    kube_proxy         = string
    coredns            = string
    pod_identity_agent = string
  })

  # A typo in a pinned version fails at apply after the cluster exists; the eksbuild suffix is easy to drop.
  validation {
    condition     = alltrue([for v in values(var.addon_versions) : can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", v))])
    error_message = "Each add-on version must look like v1.22.4-eksbuild.14."
  }
}

variable "system_nodes" {
  description = "Size of the always-on system node group (cluster add-ons, and Karpenter's controller from Day 6)."
  type = object({
    instance_types = list(string)
    size           = number # min = max = desired: a fixed size, nothing autoscales this group.
    disk_size_gib  = number
  })

  # Two nodes so the system pods survive one node being replaced (update_config replaces one at a time).
  validation {
    condition     = var.system_nodes.size >= 2
    error_message = "system_nodes.size must be at least 2."
  }

  # The EKS AL2023 AMI's root snapshot is 20 GiB; a smaller volume fails at launch, after the cluster exists.
  validation {
    condition     = var.system_nodes.disk_size_gib >= 20
    error_message = "system_nodes.disk_size_gib must be at least 20."
  }
}
