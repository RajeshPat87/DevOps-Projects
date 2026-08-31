output "application_log_group" {
  description = "CloudWatch log group for application logs"
  value       = aws_cloudwatch_log_group.application.name
}

output "alarm_names" {
  description = "All CloudWatch alarms created for this stack"
  value = [
    aws_cloudwatch_metric_alarm.rds_cpu.alarm_name,
    aws_cloudwatch_metric_alarm.rds_memory.alarm_name,
    aws_cloudwatch_metric_alarm.asg_cpu.alarm_name,
  ]
}
