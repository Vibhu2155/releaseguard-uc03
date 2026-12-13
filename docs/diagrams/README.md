# Architecture diagram sources

The two diagrams in [`../images/`](../images/) are generated, not hand-drawn. They are
built with [Python Diagrams](https://diagrams.mingrammer.com/) (mingrammer/diagrams),
which renders the official AWS Architecture Icons through Graphviz.

| Source | Output |
| --- | --- |
| `aws_architecture.py` | `docs/images/aws-architecture.png`, `docs/images/aws-architecture.svg` |
| `blue_green_rollback.py` | `docs/images/blue-green-rollback.png` |
| `theme.py` | Shared palette, cluster styling and the icon-less text node used by both |

## Regenerating

```bash
python3 -m venv .venv
.venv/bin/pip install diagrams

# Graphviz must provide the `dot` binary on PATH.
sudo apt-get install graphviz        # Debian / Ubuntu
brew install graphviz                # macOS

.venv/bin/python docs/diagrams/aws_architecture.py
.venv/bin/python docs/diagrams/blue_green_rollback.py
```

Both scripts write into `docs/images/` regardless of the working directory, so they can be
run from anywhere.

## What the diagrams are built from

Every node and arrow is transcribed from the Terraform, not from a generic reference
architecture:

- `terraform/modules/networking/` — VPC `10.0.0.0/16`, two public subnets, internet gateway
- `terraform/modules/loadbalancer/` — ALB on HTTP :80, the single `releaseguard-tg`, `/health`
- `terraform/modules/compute/` and `autoscaling/` — `t3.micro` fleet, `releaseguard-blue-asg` 2/2/2
- `terraform/modules/codedeploy/` — blue-green with traffic control, `OneAtATime`,
  `COPY_AUTO_SCALING_GROUP`, auto-rollback on `DEPLOYMENT_FAILURE` and `DEPLOYMENT_STOP_ON_ALARM`
- `terraform/modules/pipeline/` — CodeBuild project and the four-stage pipeline
- `terraform/modules/storage/`, `monitoring/`, `iam/` — artifact bucket, log groups, alarms,
  SNS topic and the four least-privilege roles
- `terraform/bootstrap/` — the S3 remote-state bucket

## Deliberately not drawn

These do not exist in the configuration, so drawing them would misrepresent the deployment:
a NAT gateway, private subnets, an HTTPS/ACM listener, a second target group, a
customer-managed KMS key, Route 53, WAF, a DynamoDB lock table (locking uses the S3
backend's `use_lockfile`), and any SNS subscription.

## Reading the colours

| Colour | Flow |
| --- | --- |
| Green | End-user HTTP traffic |
| Blue | CI/CD deployment control |
| Orange | Build artifact flow |
| Grey, dotted | Fleet membership, provisioning and log shipping |
| Red | Failure and the automatic rollback |
