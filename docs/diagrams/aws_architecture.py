#!/usr/bin/env python3
"""ReleaseGuard UC03 - AWS architecture diagram (Python Diagrams + Graphviz).

The nodes and edges below are transcribed from the Terraform in this repository,
not from a generic reference architecture:

    terraform/environments/prod/main.tf      module wiring
    terraform/modules/networking/            VPC, 2 public subnets, IGW, route table
    terraform/modules/loadbalancer/          ALB, single target group, HTTP listener
    terraform/modules/compute/               launch template (t3.micro, AL2023)
    terraform/modules/autoscaling/           releaseguard-blue-asg (2/2/2)
    terraform/modules/codedeploy/            app, deployment group, rollback, alarms
    terraform/modules/pipeline/              CodeBuild project + 4-stage pipeline
    terraform/modules/storage/               artifact bucket (SSE-S3, versioned)
    terraform/modules/monitoring/            2 log groups, 2 alarms, SNS topic
    terraform/modules/iam/                   4 least-privilege roles
    terraform/bootstrap/                     S3 remote state bucket

Deliberately absent, because the configuration does not create them: a NAT
gateway, private subnets, an HTTPS/ACM listener, a second target group, a
customer-managed KMS key, Route 53, WAF and a DynamoDB lock table (locking uses
the S3 backend's use_lockfile instead).

Regenerate (needs the ``diagrams`` package and the Graphviz ``dot`` binary):

    python3 docs/diagrams/aws_architecture.py
"""

from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import EC2, EC2AutoScaling
from diagrams.aws.devtools import Codebuild, Codedeploy, Codepipeline, DevTools
from diagrams.aws.general import User, Users
from diagrams.aws.integration import SNS
from diagrams.aws.management import Cloudwatch, SystemsManager
from diagrams.aws.network import (
    ElbApplicationLoadBalancer,
    ElasticLoadBalancing,
    InternetGateway,
)
from diagrams.aws.security import IAM, KMS
from diagrams.aws.storage import S3
from diagrams.onprem.client import Client
from diagrams.onprem.iac import Terraform
from diagrams.onprem.vcs import Github

from theme import (
    ARTIFACT,
    CLUSTER_GROUP,
    CLUSTER_PLAIN,
    CLUSTER_SUBGROUP,
    CONTROL,
    EDGE_ATTR,
    GRAPH_ATTR,
    NODE_ATTR,
    REFERENCE,
    ROLLBACK,
    USER,
    inline_svg_icons,
    text,
)

OUT_DIR = Path(__file__).resolve().parents[2] / "docs" / "images"

TITLE = (
    "ReleaseGuard UC03 — AWS blue-green CI/CD architecture\n"
    "AWS Cloud · ap-south-1 · account 398915901504 · every resource shown is provisioned by Terraform"
)


def flow(label="", color=CONTROL, width="2.0", style="solid", **attrs):
    """An arrow carrying one of the four flow types defined in theme.py."""
    return Edge(label=label, color=color, penwidth=width, style=style, **attrs)


def build_diagram():
    with Diagram(
        TITLE,
        filename=str(OUT_DIR / "aws-architecture"),
        outformat=["png", "svg"],
        direction="LR",
        curvestyle="curved",
        show=False,
        graph_attr=GRAPH_ATTR,
        node_attr=NODE_ATTR,
        edge_attr=EDGE_ATTR,
    ):
        users = Users("End users\nHTTP clients")

        with Cluster("Developer & source control", graph_attr=CLUSTER_PLAIN):
            developer = Client("Developer\npush / merge to main")
            github = Github("GitHub\nVibhu2155/releaseguard-uc03")

        with Cluster("Delivery pipeline", graph_attr=CLUSTER_GROUP):
            connection = DevTools("CodeConnections\nGitHub connection")
            pipeline = Codepipeline("CodePipeline\nreleaseguard-pipeline")
            build = Codebuild(
                "CodeBuild\nreleaseguard-build\ntests · npm audit · Trivy"
            )
            approval = User(
                "Production approver\nmanual approval\n(unconditional)"
            )
            deploy = Codedeploy(
                "CodeDeploy\nreleaseguard-app\nreleaseguard-prod\nBLUE_GREEN · OneAtATime"
            )

            with Cluster("Artifact storage", graph_attr=CLUSTER_SUBGROUP):
                artifacts = S3(
                    "S3 artifacts\nreleaseguard-artifacts\nversioned · SSE AES-256"
                )
                kms = KMS(
                    "AWS KMS\nAWS-managed key\nalias/aws/s3 · no CMK"
                )

            with Cluster("Monitoring", graph_attr=CLUSTER_SUBGROUP):
                cloudwatch = Cloudwatch(
                    "CloudWatch\n2 log groups · 2 alarms\nalarm → rollback"
                )
                sns = SNS("SNS releaseguard-alerts\nno subscription declared")

        with Cluster(
            "Runtime · VPC releaseguard-vpc · 10.0.0.0/16",
            graph_attr=CLUSTER_GROUP,
        ):
            igw = InternetGateway("Internet Gateway\n0.0.0.0/0 route")
            alb = ElbApplicationLoadBalancer(
                "ALB releaseguard-alb\nHTTP :80 · public"
            )
            target_group = ElasticLoadBalancing(
                "Target group\nreleaseguard-tg\nshared by both fleets"
            )

            with Cluster(
                "Public subnet · ap-south-1a · 10.0.1.0/24",
                graph_attr=CLUSTER_SUBGROUP,
            ):
                blue_a = EC2("Blue · V2.0.0\nt3.micro")
                green_a = EC2("Green · temporary\nt3.micro")

            with Cluster(
                "Public subnet · ap-south-1b · 10.0.2.0/24",
                graph_attr=CLUSTER_SUBGROUP,
            ):
                blue_b = EC2("Blue · V2.0.0\nt3.micro")
                green_b = EC2("Green · temporary\nt3.micro")

            blue_asg = EC2AutoScaling(
                "Blue ASG · 2 / 2 / 2\nreleaseguard-blue-asg"
            )
            green_asg = EC2AutoScaling(
                "Green ASG · 2 / 2 / 2\nreplacement, per deployment"
            )

        with Cluster("Identity & operations", graph_attr=CLUSTER_GROUP):
            iam = IAM(
                "IAM\n4 least-privilege roles\npipeline · build · deploy · EC2"
            )
            ssm = SystemsManager(
                "Systems Manager\nagent on every instance\nno SSH"
            )

        with Cluster("Infrastructure as code", graph_attr=CLUSTER_PLAIN):
            terraform = Terraform("Terraform ≥ 1.10\nenvironments/prod")
            state = S3("S3 remote state\nreleaseguard-tfstate\nversioned · use_lockfile")

        # --- deployment control (blue, solid) -----------------------------
        developer >> flow("push to main") >> github
        github >> flow("authorises") >> connection
        connection >> flow("Stage 1 · Source") >> pipeline
        pipeline >> flow("Stage 2 · Build") >> build
        build >> flow("Stage 3 · Approval") >> approval
        approval >> flow("Stage 4 · Deploy") >> deploy
        deploy >> flow("provisions replacement fleet") >> green_asg
        deploy >> flow("Block / AllowTraffic") >> target_group

        # --- artifact flow (orange, thick) --------------------------------
        build >> flow("artifact", color=ARTIFACT, width="3.0") >> artifacts
        artifacts >> flow(color=ARTIFACT, width="3.0") >> deploy
        kms >> flow(color=REFERENCE, width="1.6", style="dotted") >> artifacts

        # --- user traffic (green) -----------------------------------------
        users >> flow("HTTP :80", color=USER, width="2.6") >> igw
        igw >> flow(color=USER, width="2.6") >> alb
        alb >> flow("forward :8080", color=USER, width="2.6") >> target_group
        target_group >> flow(color=USER, width="2.6") >> blue_a
        target_group >> flow(color=USER, width="2.6", minlen="2") >> blue_b
        target_group >> flow(color=USER, width="2.2", style="dashed") >> green_a
        target_group >> flow(
            color=USER, width="2.2", style="dashed", minlen="2"
        ) >> green_b

        # --- fleet membership (grey, dotted) ------------------------------
        blue_asg >> flow(color=REFERENCE, width="1.6", style="dotted") >> blue_a
        blue_asg >> flow(color=REFERENCE, width="1.6", style="dotted", minlen="2") >> blue_b
        green_asg >> flow(color=REFERENCE, width="1.6", style="dotted") >> green_a
        green_asg >> flow(color=REFERENCE, width="1.6", style="dotted", minlen="2") >> green_b

        # --- failure and automatic rollback (red) -------------------------
        cloudwatch >> flow(color=ROLLBACK, width="2.4") >> deploy
        deploy >> flow(
            "automatic rollback to last known-good",
            color=ROLLBACK,
            width="2.4",
            style="dashed",
        ) >> blue_asg

        # --- monitoring (grey, dotted) ------------------------------------
        build >> flow("build logs", color=REFERENCE, width="1.6", style="dotted") >> cloudwatch
        cloudwatch >> flow("alarm state", color=REFERENCE, width="1.6", style="dotted") >> sns
        cloudwatch >> flow(
            "2 alarms watch the ALB and target group",
            color=REFERENCE,
            width="1.6",
            style="dotted",
            constraint="false",
        ) >> target_group

        # --- infrastructure as code ---------------------------------------
        terraform >> flow("remote state", color=REFERENCE, width="1.6", style="dotted") >> state

        with Cluster("Legend", graph_attr=CLUSTER_PLAIN):
            text("━━━━━  User traffic (HTTP)", shape="plaintext", fontcolor=USER)
            text("━━━━━  Deployment control", shape="plaintext", fontcolor=CONTROL)
            text("━━━━━  Build artifact flow", shape="plaintext", fontcolor=ARTIFACT)
            text("┅┅┅┅┅┅  Membership / reference", shape="plaintext", fontcolor=REFERENCE)
            text("━━━━━  Failure and automatic rollback", shape="plaintext", fontcolor=ROLLBACK)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    build_diagram()
    inlined = inline_svg_icons(OUT_DIR / "aws-architecture.svg")
    for suffix in ("png", "svg"):
        target = OUT_DIR / f"aws-architecture.{suffix}"
        print(f"wrote {target} ({target.stat().st_size:,} bytes)")
    print(f"inlined {inlined} AWS icons into the SVG")


if __name__ == "__main__":
    main()
