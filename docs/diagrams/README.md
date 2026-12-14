# ReleaseGuard faculty walkthrough

Open the [architecture](../images/aws-architecture.svg) and [rollback](../images/blue-green-rollback.svg) in separate tabs. Use full screen. Keep [deployment records](../DEMO-EVIDENCE.md) ready if the console is unavailable.

1. **M1 · 30 seconds.** Trace a user request from the public listener to the shared target group. Point out one Blue instance per zone. The dashed Green boxes show temporary capacity. The launch template stays under Terraform while CodeDeploy copies the serving ASG.
2. **M2 · 30 seconds.** Follow the top row from GitHub to approval. Explain how an audited ZIP travels through S3. The bucket defaults to SSE-S3. Observed pipeline objects used the AWS-managed S3 KMS key. Approval gates deployment even when source detection is enabled.
3. **M2 · 30 seconds.** Read the second image clockwise from step 1. Contrast the first validation failure with the corrected failure after a replacement received traffic. Point to the separate rollback ID.
4. **M1 · 20 seconds.** Close with the recorded two healthy V2 targets. The rollback took about 142 seconds. The evidence records mixed versions during recovery. Avoid claiming zero downtime or confirmed email delivery.

Use the [full demonstration guide](../DEMO-GUIDE.md) for questions. Keep the demonstration read-only. Main contains an intentional V3 failure. Never push, retry, approve or release to reproduce the sequence. Present historical evidence as historical unless M1 confirms live status.

## Regenerate locally

Use Python 3.12 with Graphviz (dot), Cairo and DejaVu Sans installed. From the repository root run the following in an isolated environment.

```sh
python3 -m venv /tmp/releaseguard-diagrams
. /tmp/releaseguard-diagrams/bin/activate
python -m pip install -r docs/diagrams/requirements.txt
python docs/diagrams/generate_architecture.py
```

The service helper renders Python Diagrams nodes through Graphviz and embeds their PNG icons in SVG. The fixed 1600 × 900 layout keeps both slides aligned. Edit positions and captions in the generator, then regenerate both SVGs and both 3200 × 1800 PNGs in docs/images. Check the exported slides before publishing. No AWS access is needed.
