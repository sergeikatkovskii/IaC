# What the product needs to send, which IaC/scripts/overlay_values.py writes into tcm's
# environment.env (SMTP_HOST, MAIL_FROM). Both are null until Amazon can send for the
# domain. The sign-in's two halves are a person's, typed into the vault. Neither is here.

output "smtp_host" {
  description = "Amazon's SMTP address in the region, port 587, STARTTLS at TLS 1.3 (tried 2026-12-25)."
  value       = local.ready ? "email-smtp.${var.region}.amazonaws.com" : null
}

output "mail_from" {
  value = local.ready ? "${var.sender}@${var.domain}" : null
}

output "written_here" {
  description = "Whether the records are in a zone served here, or a person types them."
  value       = local.written_here
}

output "records" {
  description = "Amazon's records for the domain, each named without it."
  value       = local.records
}

output "records_to_read" {
  description = "The same for a person, with what to do with them."
  value       = join("\n", concat([local.heading, ""], local.lines))
}
