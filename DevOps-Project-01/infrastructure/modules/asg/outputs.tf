output "asg_name" {
  description = "Auto Scaling Group name"
  value       = aws_autoscaling_group.main.name
}

output "launch_template_id" {
  description = "Launch template backing the Auto Scaling Group"
  value       = aws_launch_template.main.id
}
