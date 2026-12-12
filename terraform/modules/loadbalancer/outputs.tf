
output "alb_arn" {
  value = aws_lb.app.arn
}

output "alb_dns_name" {
  value = aws_lb.app.dns_name
}

output "alb_arn_suffix" {
  value = aws_lb.app.arn_suffix
}

output "target_group_arn" {
  value = aws_lb_target_group.app.arn
}

output "target_group_name" {
  value = aws_lb_target_group.app.name
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

output "listener_arn" {
  value = aws_lb_listener.http.arn
}

output "application_url" {
  value = "http://${aws_lb.app.dns_name}"
}
