output "glue_job_name" {
  value = aws_glue_job.booking_daily.name
}

output "glue_trigger_name" {
  value = aws_glue_trigger.booking_daily_schedule.name
}
