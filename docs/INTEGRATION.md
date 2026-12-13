\## Verified networking infrastructure



\- AWS region: ap-south-1

\- VPC ID: vpc-03be7975118202508

\- VPC CIDR: 10.0.0.0/16

\- Public subnet 1: subnet-0929851897fed7ee1

\- Public subnet 2: subnet-0757ddb452dfb4e63

\- Internet Gateway: igw-0c9f8c0da77acd3b9

\- Public route table: rtb-0df28d6467c5e4b5a

\- NAT Gateway: None

\- Networking Terraform consistency: PASS — No changes

\- Infrastructure commit: 2ea71f4



Actual EC2 outbound connectivity tests remain pending.



\## Security contract



\- Public ALB listener: HTTP port 80.

\- EC2 application port: TCP 8080.

\- EC2 application ingress: ALB security group only.

\- EC2 outbound connectivity: HTTPS port 443, subject to runtime verification.

\- SSH: Disabled.

\- Administrative access: AWS Systems Manager.

\- Public HTTPS: Not configured.



Security groups and service IAM roles are currently under implementation.



\## Blue ASG and EC2 Runtime Verification



Verification date: 2026-12-12



\- ASG: releaseguard-blue-asg

\- Min/Desired/Max capacity: 2/2/2

\- Launch Template version: 3

\- Health check type: EC2

\- Instance A: i-0b47989c535441d2a (ap-south-1a)

\- Instance B: i-0b3c56bb5cf350b91 (ap-south-1b)



Both instances verified:

\- SSM connectivity: PASS

\- Cloud-init and bootstrap: PASS

\- Node.js: v22.23.5

\- npm: 10.9.9

\- Generic node/npm executables: PASS

\- CodeDeploy Agent: 2.1.4, active

\- CloudWatch Agent: running and configured

\- Application user and directory ownership: PASS

\- npm registry connectivity: PASS

\- EC2 IAM role and S3 bucket listing: PASS



Post-ASG Terraform validation: PASS

Post-ASG Terraform plan: No changes



ALB baseline before V1:

\- Registered targets: 2

\- Healthy targets: 0

\- Reason: Target.FailedHealthChecks

\- Initial application deployment pending.



V1 source commit: 60b0ed5

V1 application version: 1.0.0



Pending:

\- Versioned S3 artifact upload and download verification

\- Initial in-place CodeDeploy deployment

\- Both ALB targets healthy

\- Actual CloudWatch log delivery

\- Terraform/CodeDeploy ASG ownership handover



First blue-green deployment remains on HOLD.

