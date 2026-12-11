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

