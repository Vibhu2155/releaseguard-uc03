\# ReleaseGuard — Auto Scaling Ownership Handover



\## Ownership model



Terraform provisioned the initial `releaseguard-blue-asg` with two EC2 instances.



After the successful V1 deployment, ownership of the replaceable fleet was transferred to CodeDeploy using a Terraform `removed` block with `destroy = false`.



The deployment group uses `ignore\_changes = \[autoscaling\_groups]` to prevent Terraform from reverting CodeDeploy-managed ASG associations.



\## Deployment configuration



\- Deployment type: BLUE\_GREEN

\- Green fleet provisioning: COPY\_AUTO\_SCALING\_GROUP

\- Traffic control: Application Load Balancer

\- Original fleet termination delay: 10 minutes

\- Automatic rollback: deployment failure and alarm-triggered deployment stop

\- Deployment notifications: SNS

\- CloudWatch alarms: availability and backend HTTP 5XX responses



\## Operational responsibilities



\- Terraform manages foundational infrastructure.

\- CodeDeploy manages replacement fleets.

\- Member 1 exclusively manages shared Terraform state and infrastructure changes.

\- The currently associated ASG must be discovered through the CodeDeploy API before fleet operations.

\- Launch template changes must be coordinated with the active ASG.



\## Recovery and cleanup



CodeDeploy-managed Auto Scaling groups are no longer tracked by Terraform.



Before final Terraform destruction:



1\. Disable pipeline execution and ensure no deployment or rollback is active.

2\. Identify all ReleaseGuard original and replacement Auto Scaling groups.

3\. Coordinate removal of deployment associations and lifecycle hooks.

4\. Scale down and delete project-owned Auto Scaling groups.

5\. Verify all project-owned EC2 instances have terminated.

6\. Review and execute an approved Terraform destroy plan.

7\. Verify remaining resources and billing.



Preserve the protected Terraform state bucket and recovery backups until cleanup verification is complete.



\## Known limitations



\- Fresh-environment provisioning requires the initial ASG bootstrap procedure before ownership handover.

\- OneAtATime deployment success does not guarantee every replacement instance succeeded.

\- Both replacement instances require independent health and version verification.

\- Target-group alarms do not independently isolate Green fleet failures.

\- Actual Blue-Green deployment and automatic rollback execution remain pending validation.



