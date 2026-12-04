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
