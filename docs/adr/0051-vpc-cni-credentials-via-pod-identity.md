# 0051. Give the VPC CNI its AWS permissions through Pod Identity, not the node role

- **Status:** accepted
- **Date:** 2026-12-07

## Context
The VPC CNI (`aws-node`, the `vpc-cni` add-on) calls EC2 APIs to attach network interfaces to nodes and
assign pod IP addresses. AWS's recommended policy for it, `AmazonEKS_CNI_Policy`, allows creating,
attaching, deleting and modifying network interfaces in the account.

The common setup attaches that policy to the node IAM role. Every process that can use the node's
credentials then holds it too. The node launch template sets the instance metadata hop limit to 1
(IMDSv2), which keeps ordinary pods away from the node role, but host-network pods still reach it.

The add-on supports EKS Pod Identity (`aws eks describe-addon-configuration` lists ServiceAccount
`aws-node` and `AmazonEKS_CNI_Policy`). The Pod Identity agent is already installed, and the platform
uses Pod Identity for every other workload that calls AWS (CLAUDE.md §2). IAM roles and Pod Identity
associations cost nothing.

## Decision
The VPC CNI gets `AmazonEKS_CNI_Policy` through its own IAM role, `<cluster>-vpc-cni`, associated
with the `kube-system/aws-node` ServiceAccount through the add-on's `pod_identity_association`. The
node role keeps only `AmazonEKSWorkerNodePolicy` and `AmazonEC2ContainerRegistryPullOnly`.

## Alternatives considered
| Option | Pros | Cons |
| --- | --- | --- |
| Pod Identity for `aws-node` (chosen) | Network-interface permissions only in the CNI's pods; same mechanism as every other workload that calls AWS (LB controller, Karpenter, apps); the node role loses the CNI policy, so its credentials are worth less if stolen | One more role and association; if they break, pods get no IP addresses and new nodes may stay `NotReady` |
| `AmazonEKS_CNI_Policy` on the node role | Simplest; the default in many guides and in the community module | Anything that reaches the node's credentials can change network interfaces across the account |
| IRSA for `aws-node` | Least privilege; older and widely documented | Needs an OIDC provider per cluster; the platform standard is Pod Identity, not IRSA |

## Consequences
- The node role can join the cluster, pull images, and let the Pod Identity agent request credentials
  on behalf of pods (`eks-auth:AssumeRoleForPodIdentity`, which only returns roles that EKS has
  associated with a pod's ServiceAccount). A pod that escapes to the host gets no
  network-interface permissions from it.
- The CNI depends on the Pod Identity agent. Both are DaemonSets that exist before the node group;
  the agent runs on the host network, so it needs no pod IP address from the CNI, and there is no
  circular dependency.
- A broken role or association shows up as pods stuck in `ContainerCreating` without an IP address.
  First checks: `kubectl -n kube-system logs ds/aws-node` and
  `aws eks list-pod-identity-associations --cluster-name <cluster>`.
- On destroy, the role's policy is detached only after the add-on is removed (`depends_on` in the
  module), so the CNI can release network interfaces while it is being removed.
- Karpenter's nodes (Day 6) can use the same node role without gaining CNI permissions.

## In short

The VPC CNI needs permission to change network interfaces. Instead of putting that on the node
role, where anything that reaches the node's credentials could use it, we give it to the CNI's own
ServiceAccount through Pod Identity, the same mechanism every workload that calls AWS uses. The
node role only joins the cluster and pulls images. The trade-off is one more role and association to get right: if
they break, pods get no IP addresses.
