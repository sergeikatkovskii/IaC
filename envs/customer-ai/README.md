# customer-ai — a stand-in for an organization's own Azure AI resource

tcm KAT-667 lets an organization bring its own AI key, and T-005 adds Azure: an
organization's own Azure OpenAI (GPT) and Claude in Microsoft Foundry, called with the
organization's key. This root makes one such resource, so T-005 can call a real one.

It is **not an environment**. It has no cluster, vault or database, and nothing in
staging or production reads it. It lives in a state of its own
(`customer-ai/katachi.tfstate`), so applying or destroying it never touches staging's.

It is the opposite of `modules/foundry` on purpose. Katachi's own resource holds no key
(KAT-650). This one exists to be called with one, as a customer's is.

## What it makes

- A resource group, `katachi-customer-ai`.
- A Foundry resource (`AIServices`, S0) that takes a key and answers only the addresses
  you name.
- One GPT deployment: `gpt-6-luna`, version 2026-09-22, at 10 thousand tokens a minute.
- **No Claude**, unless you choose it (below).

## What it costs

Nothing while it sits there. The resource has no monthly fee, and Global Standard bills
per token: gpt-6-luna is 0.10 USD per million tokens in and 0.50 out. A live check spends
a fraction of a cent. The deployment's capacity is drawn from the subscription's quota
for the model, the same quota staging's deployment draws on.

## Apply it (yours, as every apply is)

**Before the first apply**, the same three things staging needs in tcm's
`docs/runbooks/staging.md`:

- `envs/global` applied (step 4): it made the state account this root's backend names.
- `Microsoft.CognitiveServices` registered in AZ2-NonProd (step 2).
- The subscription's Foundry quota tier is `Tier 1` or higher (step 2). A Free-tier
  subscription has no quota for gpt-6-luna, and the apply would fail on the deployment.

If Azure says the name is taken, change `name` in `terraform.tfvars`: it is also the
resource's subdomain, unique across Azure.

1. **The subscription's id, read from Azure and never printed**, as tcm's
   `docs/runbooks/staging.md` step 2 reads it, with `az` in staging's tenant (its step 0).
   Then the local values file, which
   `.gitignore` keeps on your machine: the two values this public repository never holds.
   The address is the one the live check runs from, as a bare IP.

   ```bash
   cd ~/Developer/IaC
   SUB=$(az rest --method get --url "https://management.azure.com/subscriptions?api-version=2022-12-01" \
     --query "value[?displayName=='AZ2-NonProd'].subscriptionId | [0]" -o tsv)
   umask 077
   printf 'subscription_id   = "%s"\nallowed_ip_ranges = ["%s"]\n' "$SUB" "YOUR.PUBLIC.IP.ADDRESS" \
     > envs/customer-ai/customer-ai.local.tfvars
   ```

2. **Plan, price, apply.** `init` is told the subscription because a backend block can't
   take a variable, and this one must not hold the id (the staging runbook's step 5 says the same).

   ```bash
   terraform -chdir=envs/customer-ai init -backend-config="subscription_id=$SUB"
   terraform -chdir=envs/customer-ai plan -var-file=customer-ai.local.tfvars -out=customer-ai.tfplan
   terraform -chdir=envs/customer-ai show -json customer-ai.tfplan > /tmp/customer-ai.json && python3 scripts/price.py /tmp/customer-ai.json
   terraform -chdir=envs/customer-ai apply customer-ai.tfplan
   rm envs/customer-ai/customer-ai.tfplan /tmp/customer-ai.json
   ```

3. **Take the key out for the live check.** Type the script's path. It prints where the
   key went and its last four characters, never the key:

   ```bash
   envs/customer-ai/save-key.sh
   ```

4. `terraform -chdir=envs/customer-ai output` gives the addresses T-005 types:
   `endpoint`, `openai_v1_url`, `anthropic_url`, and the deployment names.

## Claude

Deploying Claude **accepts Anthropic's Marketplace terms in your organization's name**.
Microsoft's own sample (Azure-Samples/claude) says so, because its deployment carries
`modelProviderData`: who buys, from which country, in which industry. So nothing here
deploys Claude until you choose it, in the local file:

```hcl
anthropic_terms_accepted = true
claude_organization = {
  name         = "<your organization's name>"
  country_code = "<two letters, e.g. MX>"
  industry     = "technology"
}
claude_deployments = {
  "<a Claude model, as Foundry's catalog names it>" = { version = "1", capacity = 10 }
}
```

Read <https://www.anthropic.com/legal/commercial-terms> first. Two things may stop it:

- **The billing country.** The Marketplace sells Claude only in Microsoft-managed
  countries, and Mexico is probably not one (tcm KAT-650 §8). The apply will say.
- **The model's name.** Foundry's catalog lists the Claude models and versions it sells.
  Microsoft's sample deploys `claude-sonnet-4-6`, version `1`.

## Destroy it after the live check

```bash
terraform -chdir=envs/customer-ai plan -destroy -var-file=customer-ai.local.tfvars -out=customer-ai.tfplan
terraform -chdir=envs/customer-ai apply customer-ai.tfplan && rm envs/customer-ai/customer-ai.tfplan
```

Then delete `~/.config/katachi-kat667/azure-ai.key`.
