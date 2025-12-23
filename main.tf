provider "aws" {
  region = "us-east-1"
}

data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"] # Specifies the AMI is owned by Amazon Web Services

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-arm64"] # Uses a wildcard to match the latest version
  }

  filter {
    name   = "architecture"
    values = ["arm64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_vpc" "default_vpc" {
  default = true
}

resource "aws_instance" "k3s_server" {
  ami             = data.aws_ami.amazon_linux_2023.id
  instance_type   = "t4g.medium"
  security_groups = [aws_security_group.allow_all.name]

  iam_instance_profile = "SSMManagedInstanceCoreRole"

  user_data = <<-EOF
    #!/bin/bash
    # Redirect all output to a log file for debugging
    exec > >(tee /var/log/user-data.log|logger -t user-data -s 2>/dev/console) 2>&1

    echo "Starting K3s Installation..."

    # 1. Wait for network to be ready and get IMDSv2 Token
    # We use a loop because sometimes the metadata service is not ready the millisecond the OS boots
    for i in {1..5}; do
      IMDS_TOKEN=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
      if [ ! -z "$IMDS_TOKEN" ]; then break; fi
      sleep 2
    done

    # 2. Get Public IP
    PUBLIC_IP=$(curl -H "X-aws-ec2-metadata-token: $IMDS_TOKEN" -s http://169.254.169.254/latest/meta-data/public-ipv4)
    echo "Using Public IP: $PUBLIC_IP"

    # 3. Install K3s with explicit environment variables
    # We export PATH to ensure the installer can find everything it needs
    export PATH=$PATH:/usr/local/bin:/usr/bin:/bin
    
    curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server \
      --tls-san $PUBLIC_IP \
      --flannel-external-ip \
      --node-external-ip $PUBLIC_IP \
      --write-kubeconfig-mode 644" \
      K3S_TOKEN="12345" sh -s -

    echo "K3s installation process completed."
  EOF

  tags = {
    Name = "k3s-server"
  }
}

resource "aws_security_group" "allow_all" {
  name        = "allow_all"
  description = "Allow all inbound and outbound traffic"
  vpc_id      = data.aws_vpc.default_vpc.id

  tags = {
    Name = "allow_all"
  }
}

resource "aws_security_group_rule" "allow_all" {
  type              = "ingress"
  to_port           = 0
  protocol          = "-1"
  from_port         = 0
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.allow_all.id
}

resource "aws_security_group_rule" "allow_all_outbound" {
  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.allow_all.id
}