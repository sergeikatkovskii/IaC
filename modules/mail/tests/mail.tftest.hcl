# tcm KAT-684 T-004 — mail through Amazon's service (SES), the founder's decision of
# 2026-12-25. Nothing of Amazon's is made here: this holds the DNS records that let it
# send in our name, and says where and as whom the product sends.
mock_provider "azurerm" {}

variables {
  domain              = "staging.example.test"
  zone_name           = "staging.example.test"
  resource_group_name = "katachi-test"
  # Amazon gives three. The part after the token differs by region and by domain.
  dkim_values = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "ccc333.dkim.us-east-2.amazonses.com"]
}

run "the_records_go_into_the_zone_served_here" {
  command = plan

  assert {
    condition = { for r in azurerm_dns_cname_record.dkim : r.name => r.record } == {
      "aaa111._domainkey" = "aaa111.dkim.amazonses.com"
      "bbb222._domainkey" = "bbb222.dkim.amazonses.com"
      "ccc333._domainkey" = "ccc333.dkim.us-east-2.amazonses.com"
    }
    error_message = "Each of Amazon's three keys has a record named after its own token."
  }

  assert {
    condition     = length(azurerm_dns_mx_record.bounce) == 1 && azurerm_dns_mx_record.bounce[0].name == "bounce" && [for r in azurerm_dns_mx_record.bounce[0].record : "${r.preference} ${r.exchange}"] == ["10 feedback-smtp.us-east-2.amazonses.com"]
    error_message = "A mail that comes back goes to Amazon in the region that sent it; Amazon asks for exactly one MX record."
  }

  assert {
    condition     = azurerm_dns_txt_record.bounce[0].name == "bounce" && [for r in azurerm_dns_txt_record.bounce[0].record : r.value] == ["v=spf1 include:amazonses.com ~all"]
    error_message = "Amazon may send for the name mail comes back to."
  }

  assert {
    condition     = azurerm_dns_txt_record.dmarc[0].name == "_dmarc" && [for r in azurerm_dns_txt_record.dmarc[0].record : r.value] == ["v=DMARC1; p=reject; adkim=s; aspf=s"]
    error_message = "Nobody else sends in the name of a zone that is ours alone, so mail that fails the check is refused. And no name below it speaks for it: cert-manager may write a text there (modules/acme)."
  }

  assert {
    condition     = toset([for r in concat(values(azurerm_dns_cname_record.dkim), azurerm_dns_mx_record.bounce, azurerm_dns_txt_record.bounce, azurerm_dns_txt_record.dmarc) : r.zone_name]) == toset(["staging.example.test"])
    error_message = "Every record is in the mail domain's own zone."
  }
}

# Production: katachi.io is kept at GoDaddy, and will hold the records of the mailboxes people read.
run "where_the_dns_is_elsewhere_nothing_is_written" {
  command = plan

  variables {
    domain    = "example.test"
    zone_name = ""
  }

  assert {
    condition     = length(azurerm_dns_cname_record.dkim) + length(azurerm_dns_mx_record.bounce) + length(azurerm_dns_txt_record.bounce) + length(azurerm_dns_txt_record.dmarc) == 0
    error_message = "No record is made for a domain whose DNS is somewhere else."
  }

  assert {
    condition = jsonencode(output.records) == jsonencode([
      { name = "aaa111._domainkey", type = "CNAME", value = "aaa111.dkim.amazonses.com", priority = null },
      { name = "bbb222._domainkey", type = "CNAME", value = "bbb222.dkim.amazonses.com", priority = null },
      { name = "ccc333._domainkey", type = "CNAME", value = "ccc333.dkim.us-east-2.amazonses.com", priority = null },
      { name = "bounce", type = "MX", value = "feedback-smtp.us-east-2.amazonses.com", priority = 10 },
      { name = "bounce", type = "TXT", value = "v=spf1 include:amazonses.com ~all", priority = null },
    ])
    error_message = "Each record a person types has its name, its type and its value, and none is at the domain itself, which is for the mailboxes people read."
  }

  assert {
    condition     = alltrue([for r in output.records : !strcontains(r.name, "example.test") && r.name != "@"])
    error_message = "A name is written the way GoDaddy takes it: without the domain. With it, GoDaddy makes a name with the domain twice."
  }

  assert {
    condition     = strcontains(output.records_to_read, "Type these where example.test's DNS is kept") && alltrue([for r in output.records : strcontains(output.records_to_read, r.value)])
    error_message = "What a person reads says what to do with the records, and leaves none out."
  }

  # It judges everybody's mail at the domain, the founder's own too, so it is no part of the
  # list, and the weakest one there is.
  assert {
    condition     = strcontains(output.records_to_read, "only if example.test has no _dmarc record yet") && strcontains(output.records_to_read, "v=DMARC1; p=none; adkim=s; aspf=s")
    error_message = "The DMARC record of a domain that others send from is never replaced, and starts by refusing nothing. But no name below the domain speaks for it."
  }
}

run "a_zone_of_another_name_is_not_the_mail_domains" {
  command = plan

  variables {
    domain    = "example.test"
    zone_name = "app.example.test"
  }

  assert {
    condition     = length(azurerm_dns_cname_record.dkim) + length(azurerm_dns_mx_record.bounce) + length(azurerm_dns_txt_record.bounce) + length(azurerm_dns_txt_record.dmarc) == 0
    error_message = "Records for example.test do nothing in app.example.test's zone, so they are printed, never written there."
  }

  assert {
    condition     = strcontains(output.records_to_read, "Type these where example.test's DNS is kept")
    error_message = "And the person is told to type them."
  }
}

run "written_records_are_printed_too_and_say_so" {
  command = plan

  assert {
    condition     = strcontains(output.records_to_read, "Written into the zone staging.example.test") && strcontains(output.records_to_read, "aaa111._domainkey")
    error_message = "Nobody types a record that is there already."
  }
}

run "the_product_is_told_where_and_as_whom_to_send" {
  command = plan

  assert {
    condition     = output.smtp_host == "email-smtp.us-east-2.amazonaws.com"
    error_message = "Amazon's own address in Ohio, which takes TLS 1.3 (tried 2026-12-25)."
  }

  assert {
    condition     = output.mail_from == "donotreply@staging.example.test"
    error_message = "Mail comes from the domain's one sender."
  }
}

run "another_region_moves_the_host_and_the_record_together" {
  command = plan

  variables {
    region = "eu-central-1"
  }

  assert {
    condition     = output.smtp_host == "email-smtp.eu-central-1.amazonaws.com" && one(azurerm_dns_mx_record.bounce[0].record).exchange == "feedback-smtp.eu-central-1.amazonses.com"
    error_message = "A mail sent in one region comes back in the same one."
  }
}

# Before Amazon knows the domain there is nothing to sign with, and it refuses to send.
run "until_amazons_values_are_typed_there_is_nowhere_to_send" {
  command = plan

  variables {
    dkim_values = []
  }

  assert {
    condition     = output.smtp_host == null && output.mail_from == null
    error_message = "An environment Amazon can't send for says so here, not when first boot mails the operators."
  }

  assert {
    condition     = strcontains(output.records_to_read, "Amazon's three values are not typed yet")
    error_message = "And it says what is missing."
  }
}

run "a_records_name_typed_for_its_value_is_refused" {
  command = plan

  variables {
    dkim_values = ["aaa111._domainkey.staging.example.test", "bbb222.dkim.amazonses.com", "ccc333.dkim.amazonses.com"]
  }

  expect_failures = [var.dkim_values]
}

run "two_of_the_three_are_refused" {
  command = plan

  variables {
    dkim_values = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com"]
  }

  expect_failures = [var.dkim_values]
}

run "one_typed_twice_is_refused" {
  command = plan

  variables {
    dkim_values = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "bbb222.dkim.amazonses.com"]
  }

  expect_failures = [var.dkim_values]
}
