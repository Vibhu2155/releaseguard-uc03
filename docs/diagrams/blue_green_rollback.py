#!/usr/bin/env python3
"""ReleaseGuard UC03 - blue-green deployment and automatic rollback diagram.

Follows the real deployment group in terraform/modules/codedeploy/main.tf
(BLUE_GREEN + WITH_TRAFFIC_CONTROL, COPY_AUTO_SCALING_GROUP, OneAtATime,
terminate blue after 10 minutes) and the real failure that was demonstrated:

    d-0KF5GU17M  V3.0.0  ValidateService and AllowTraffic succeeded, then
                         AfterAllowTraffic exited 1
    d-BQR4WRUW9  V2.0.0  created by CodeDeploy (creator codeDeployRollback),
                         Succeeded in ~2 min 22 s, production back on V2.0.0

Regenerate (needs the ``diagrams`` package and the Graphviz ``dot`` binary):

    python3 docs/diagrams/blue_green_rollback.py
"""

from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import EC2AutoScaling
from diagrams.aws.devtools import Codedeploy
from diagrams.aws.general import Users
from diagrams.aws.network import ElbApplicationLoadBalancer, ElasticLoadBalancing

from theme import (
    CLUSTER_PLAIN,
    CONTROL,
    EDGE_ATTR,
    GRAPH_ATTR,
    NODE_ATTR,
    ROLLBACK,
    USER,
    text,
)

OUT_DIR = Path(__file__).resolve().parents[2] / "docs" / "images"

TITLE = (
    "ReleaseGuard UC03 — blue-green deployment and automatic rollback\n"
    "d-0KF5GU17M (V3.0.0) failed in AfterAllowTraffic → d-BQR4WRUW9 rolled production back to V2.0.0 in ~2 min 22 s"
)


def flow(label="", color=CONTROL, width="2.0", style="solid", **attrs):
    return Edge(label=label, color=color, penwidth=width, style=style, **attrs)


def build_diagram():
    with Diagram(
        TITLE,
        filename=str(OUT_DIR / "blue-green-rollback"),
        outformat="png",
        direction="LR",
        curvestyle="curved",
        show=False,
        graph_attr=GRAPH_ATTR,
        node_attr=NODE_ATTR,
        edge_attr=EDGE_ATTR,
    ):
        users = Users("End users")
        alb = ElbApplicationLoadBalancer("ALB releaseguard-alb\nHTTP :80")
        deploy = Codedeploy("CodeDeploy\nreleaseguard-prod\nOneAtATime")
        target_group = ElasticLoadBalancing(
            "Target group\nreleaseguard-tg\nHTTP :8080 · /health"
        )

        with Cluster("Fleets · blue serving, green temporary", graph_attr=CLUSTER_PLAIN):
            blue = EC2AutoScaling(
                "Blue · V2.0.0\n2 × t3.micro"
            )
            green = EC2AutoScaling(
                "Green · V3.0.0\n2 × t3.micro"
            )

        failure = text(
            "AfterAllowTraffic\nexits 1 (deliberate)",
            shape="box",
            style="rounded,filled",
            fillcolor="#FBE9EC",
            color=ROLLBACK,
            fontcolor=ROLLBACK,
            fontsize="17",
            penwidth="2.0",
            width="2.6",
            height="0.9",
        )

        # --- traffic (green) ----------------------------------------------
        users >> flow("HTTP :80", color=USER, width="2.6") >> alb
        alb >> flow("forward :8080", color=USER, width="2.6") >> target_group
        target_group >> flow("V2.0.0 serving", color=USER, width="2.6") >> blue
        target_group >> flow(
            "2 · AllowTraffic — traffic moves to green",
            color=USER,
            width="2.2",
            style="dashed",
        ) >> green

        # --- the deployment (blue) ----------------------------------------
        deploy >> flow(
            "1 · provision green fleet\n(COPY_AUTO_SCALING_GROUP)"
        ) >> green

        # --- the failure and the rollback (red) ---------------------------
        green >> flow(
            "3 · AfterAllowTraffic fails", color=ROLLBACK, width="2.4"
        ) >> failure
        failure >> flow(
            "4 · DEPLOYMENT_FAILURE\n→ automatic rollback",
            color=ROLLBACK,
            width="2.6",
            constraint="false",
        ) >> deploy
        deploy >> flow(
            "5 · rollback d-BQR4WRUW9\nrestores V2.0.0",
            color=ROLLBACK,
            width="2.6",
            style="dashed",
        ) >> blue


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    build_diagram()
    target = OUT_DIR / "blue-green-rollback.png"
    print(f"wrote {target} ({target.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
