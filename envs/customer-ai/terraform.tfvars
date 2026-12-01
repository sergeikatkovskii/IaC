# The stand-in's values. Committed on purpose: names, a region and sizes, not secrets.
#
# ⚠ This repository is PUBLIC. What is never committed stays REPLACE here, refused by
# `terraform plan` until it is given, in envs/customer-ai/customer-ai.local.tfvars,
# which .gitignore keeps on the founder's machine (README.md writes it):
#   subscription_id      the non-production subscription's id, read from Azure, never typed
#   allowed_ip_ranges    the address the live check runs from, as a bare IP
# and, only if Claude is wanted: anthropic_terms_accepted, claude_organization and
# claude_deployments (README.md, "Claude").

subscription_id     = "REPLACE"
subscription_name   = "AZ2-NonProd"
location            = "centralus"
resource_group_name = "katachi-customer-ai"

# Unique across Azure: it is also the resource's subdomain.
name = "katachi-customer-ai-01"

allowed_ip_ranges = ["REPLACE"]

# The cheapest GPT the plan's AI also uses (tcm KAT-650: gpt-6-luna, version
# 2026-09-22, 0.10 in and 0.50 out USD per million tokens, no monthly fee). Ten
# thousand tokens a minute is plenty for a live check, and is drawn from the same
# subscription quota as staging's deployment.
gpt_deployments = {
  "gpt-6-luna" = { version = "2026-09-22", capacity = 10 }
}

# No Claude by default: deploying it accepts Anthropic's Marketplace terms (README.md).
claude_deployments = {}
