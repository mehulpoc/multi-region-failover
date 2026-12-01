mock_provider "aws" {}

run "creates_regional_wildcard_acm_certificate" {
  command = plan

  variables {
    domain_name               = "dev.example.com"
    hosted_zone_id            = "Z0000000000PUBLIC"
    create_validation_records = false
  }

  assert {
    condition     = aws_acm_certificate.this.domain_name == "dev.example.com"
    error_message = "Expected ACM certificate primary domain to match var.domain_name."
  }

  assert {
    condition     = aws_acm_certificate.this.validation_method == "DNS"
    error_message = "Expected ACM certificate to use DNS validation."
  }

  assert {
    condition     = contains(aws_acm_certificate.this.subject_alternative_names, "*.dev.example.com")
    error_message = "Expected wildcard SAN *.dev.example.com by default."
  }
}
