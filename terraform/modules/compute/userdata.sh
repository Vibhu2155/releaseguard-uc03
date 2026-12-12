#!/bin/bash
set -euo pipefail

exec > >(tee -a /var/log/releaseguard-bootstrap.log) 2>&1

echo "Starting ReleaseGuard bootstrap"

# 1. Enable AWS Systems Manager
systemctl enable --now amazon-ssm-agent

# 2. Install Node.js and required packages
dnf install -y \
  nodejs22 \
  nodejs22-npm \
  wget \
  unzip \
  amazon-cloudwatch-agent

# 3. Configure Node.js 22 as default
alternatives --set node /usr/bin/node-22

node --version
npm --version
node-22 --version
npm-22 --version

test "$(node -p 'process.versions.node.split(".")[0]')" = "22"

# 4. Create application user and group
getent group releaseguard >/dev/null || \
  groupadd --system releaseguard

id releaseguard >/dev/null 2>&1 || \
  useradd --system \
    --gid releaseguard \
    --home-dir /opt/uc03-app \
    --no-create-home \
    --shell /sbin/nologin \
    releaseguard

# 5. Prepare application directory
install -d -m 0755 \
  -o releaseguard -g releaseguard \
  /opt/uc03-app

# 6. Prepare application logging
install -d -m 0750 \
  -o releaseguard -g releaseguard \
  /var/log/releaseguard

touch /var/log/releaseguard/application.log

chown releaseguard:releaseguard \
  /var/log/releaseguard/application.log

chmod 0640 /var/log/releaseguard/application.log

# 7. Prepare CloudWatch Agent configuration
mkdir -p /opt/aws/amazon-cloudwatch-agent/etc

cat > /opt/aws/amazon-cloudwatch-agent/etc/releaseguard.json <<'EOF'
{
  "agent": {
    "region": "ap-south-1",
    "run_as_user": "root"
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/releaseguard/application.log",
            "log_group_name": "/releaseguard/prod/application",
            "log_stream_name": "{instance_id}"
          }
        ]
      }
    }
  }
}
EOF

# 8. Install CodeDeploy Agent
cd /tmp

wget --tries=3 --timeout=30 \
  -O install \
  https://aws-codedeploy-ap-south-1.s3.ap-south-1.amazonaws.com/latestv2/install

chmod +x install

./install auto

systemctl enable --now codedeploy-agent


# Start CloudWatch Agent using local configuration
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config \
  -m ec2 \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/releaseguard.json \
  -s

systemctl enable amazon-cloudwatch-agent
systemctl is-active amazon-cloudwatch-agent

# 9. Verify bootstrap prerequisites
systemctl is-active amazon-ssm-agent
systemctl is-active codedeploy-agent

id releaseguard

ls -ld /opt/uc03-app
ls -ld /var/log/releaseguard

echo "ReleaseGuard bootstrap completed successfully"
