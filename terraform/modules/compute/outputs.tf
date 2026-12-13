
output "launch_template_id" {
  value = aws_launch_template.app.id
}

output "launch_template_version" {
  value = aws_launch_template.app.latest_version
}

output "ami_id" {
  value = data.aws_ami.selected.id
}

output "instance_type" {
  value = var.instance_type
}
