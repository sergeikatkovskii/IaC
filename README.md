# IaC

Infrastructure for Katachi that is **committed configuration rather than portal
state**. Anything clicked into a portal is invisible to review, undiscoverable at
3 a.m., and gone when the subscription is rebuilt.

**Terraform creates; Ansible sets up; the pipeline deploys** (KAT-648, ARD-059 §8, the
founder's line of 2026-11-05). This repository holds the first two. Each release is
`tcm/deploy/release.py`, which the pipeline runs and a person can run too.

## Layout

```
modules/            Reusable components. No provider block, no backend, no state.
  network/            the virtual network, the nodes' subnet, the database's delegated subnet, and
                      one each for the small machine and for Azure's Bastion
  logs/               one Log Analytics workspace, capped per day
  app-logs/           the app's standard output: a workspace and a cap of its own, Basic plan,
                      two alerts; only when collect_app_logs is on (tcm KAT-661 T-004)
  cluster/            AKS: a control address that only its own network knows (tcm KAT-688), Entra ID
                      and Azure RBAC, workload identity, the Key Vault CSI driver, and the
                      monitoring add-on when a workspace for container logs is named
  way-in/             the small machine that leads to that address and nowhere else. Nobody reaches
                      it but through a Bastion, which it takes away when nobody is left, and the
                      part of a release that needs the cluster runs on it (tcm KAT-688, ARD-069)
  identities/         one identity per unit, the pipeline's, and their federated sign-ins
  power/              the sign-in of staging's switch, which puts it to sleep each night
  registry/           the container registry: the kubelet pulls, the pipeline pushes, and
                      production's pipeline reads staging's (tcm KAT-684 T-006)
  vault/              a Key Vault (used twice: the app vault, and the admin vault)
  database/           PostgreSQL Flexible Server 15, private, TLS 1.3 only
  storage/            tenant files, in KAT-417's shape, and the one role the units that do
                      storage work hold on its container (KAT-418)
  foundry/            the plan's AI: a keyless Foundry resource that answers only the nodes'
                      subnet, its model deployments, and the role the backend calls it with (KAT-650)
  customer-ai/        a stand-in for an organization's OWN AI resource, which takes a key: GPT,
                      and Claude only once Anthropic's terms are accepted (tcm KAT-667 T-009)
  edge/               the public gateway's static address, and the DNS records of the two public
                      hosts when the zone is served here (never the operator console's)
  mail/               the DNS records that let Amazon send Katachi's mail (tcm KAT-684 T-004)
  environment/        all of the above for one environment, plus storage-detection
  storage-detection/  KAT-417's storage logging and its three security alerts

envs/               Root configurations. One directory per environment = one state file.
  global/             the state backend and the monthly budget, applied first
  staging/            calls modules/environment with staging's values
  production/         the same call with production's values
  customer-ai/        not an environment: modules/customer-ai in a state of its own, applied
                      for tcm KAT-667's live check and destroyed after (its README)

scripts/            price.py (what a plan costs a month), overlay_values.py (tcm's environment.env),
                    try_the_machine.py and try_the_runner.py (the small machine in a container, set up
                    from the very document Azure gets, and asked for everything it promises)
ansible/            platform.yml: Envoy Gateway, cert-manager, the public gateway and its certificate,
                    and the operator console's gateway, which has no public address
```

**The split is what keeps two environments honest.** A module holds *how* something
is built; `modules/environment` composes them once; an env root holds *which*
subscription, *which* names and *which* state file. Staging and production therefore
differ by `terraform.tfvars`, not by two copies of the same configuration that drift.

Environment names mirror the product's own `ENVIRONMENT` values (KAT-S10:
`staging` and `production`, where a dev AKS cluster is `staging`), rather than
introducing a third vocabulary for the same idea.

## Order of operations

Nothing is applied until the founder has read the plan and its monthly price
(KAT-648 FR10).

```bash
# 1. Once per subscription: the state backend and the budget.
cd envs/global && terraform init && terraform plan -out tfplan
terraform show -json tfplan > plan.json && python3 ../../scripts/price.py plan.json
terraform apply tfplan

# 2. An environment, priced against the ceiling before it is applied.
cd ../staging && terraform init && terraform plan -out tfplan
terraform show -json tfplan > plan.json && python3 ../../scripts/price.py plan.json --ceiling <the founder's>
terraform apply tfplan          # only after he has read both

# 3. tcm's overlay values, from the outputs (no identifier is typed twice).
terraform output -json > outputs.json
python3 ../../scripts/overlay_values.py staging --outputs outputs.json

# 4. The platform, by a person, dry run first. Only the cluster's own network knows its control
#    address, so this is typed in the way in: the window that tcm's `deploy/release.py inside` opens.
cd ../../ansible && ./bootstrap.sh
./.venv/bin/ansible-playbook -i inventories/staging platform.yml --check --diff
./.venv/bin/ansible-playbook -i inventories/staging platform.yml
```

Then, in tcm: `deploy/ansible/setup.yml` (the namespace and its rights) and
`secrets.yml` (the vault's values), first boot with `first_boot_open = true` and
then back to `false`, and the first release through the pipeline.

`envs/global` must come first: `envs/*/backend.tf` names the storage account it
creates, and a backend block cannot take variables, so those values are literal and
must match. Authentication is your `az login` session throughout; the env backends set
`use_azuread_auth = true`, so no storage account key is written to a file or exported
into a shell.

## What is still a placeholder

Every one is a `REPLACE` (or a `0`) that `terraform plan`, or the playbook's first
task, refuses. It is not a value that merely looks wrong.

| Value | Where | Whose answer |
|---|---|---|
| `subscription_id` | **never committed**: `<root>/<name>.local.tfvars`, which `.gitignore` keeps local, read from Azure by the subscription's name | §8 Q1: staging in AZ2-NonProd, production in AZ1-TCM; each root checks `subscription_name` against it |
| `app_host`, `mcp_host`, `admin_host` | staging (answered: `staging.katachi.io` and its `mcp.` and `admin.`) and production tfvars, `ansible/inventories/*` | the founder, §8 Q2; the last is a name with no public record (*The two gateways* below) |
| `operator_ip_ranges` | **never committed**: the same `.local.tfvars`, as a bare IP (Azure Storage refuses `/32`) | the address Terraform and `secrets.yml` run from |
| `monthly_budget` | `envs/global/<subscription>.tfvars` (staging's: 450 USD) | the founder, §8 Q7 |
| `acme_email`, the gateway's address | `ansible/inventories/{staging,production}` | the contact for Let's Encrypt; Terraform's outputs |

The database tier (B2s) and Azure's managed PostgreSQL are §8 Q3's recommendation,
built as the default and changeable in tfvars.

## The database is never deleted from here

Azure deletes a PostgreSQL server's backups with it, so `modules/database` sets `prevent_destroy`.
A plan that would delete or replace the server stops with *Instance cannot be destroyed*. Three
changes would: another subnet, copies in a second region, and tearing an environment down. Each
needs that line changed by hand first, and its data moved or given up.

Azure brings a database back to a moment as a new server with a name of its own. A person then
takes the old one out of the state and imports the new one, so the state says which server is
ours, and the name in the code is only for the first. The steps are in tcm,
`docs/runbooks/restore.md`, part 8.

## The two gateways

`ansible/platform.yml` makes two gateways, each served by an Envoy of its own.

- **`katachi` is the public one.** It has the static address Terraform made, and it serves
  the app and the MCP host over TLS 1.3 with a certificate from Let's Encrypt. Plain HTTP
  only redirects, and answers the certificate's challenge.
- **`katachi-console` serves the operator console and has no public address** (tcm KAT-679,
  ARD-067). Its Service is a `ClusterIP`, so it costs nothing and the internet has no way to
  it. No DNS record, public listener or public certificate names it. An operator opens it
  with one command from tcm, `deploy/release.py console`. It goes through the way in, and then
  through the cluster's API, under the sign-in that API already asks for.

**Each writes one short line for a request** (tcm KAT-689): when it came, from which network
address, the answer's number, and why the gateway itself refused it. Envoy's own default also
writes the page's whole address, where a mailed link has its secret, and the browser. The log
isn't off, because it's how a person sees where an attack comes from. Nothing collects it. How
to read it: tcm's `docs/runbooks/app-logs.md`.

The console's certificate comes from an authority of its own, `console-ca`, made and kept in
the cluster. That authority may sign for the console's name and for nothing else, and only
the edge's namespace may ask it. Its certificate, never its key, is published in the
ConfigMap `console-ca`, because an operator's machine has to trust it once. Nothing here
gives cert-manager a right to change DNS.

The playbook's last step reads the console's Service from the cluster and refuses one that
anything outside could reach. `ansible/tests/` reads the same promises from the templates,
with every inventory's values.

## Four rules for this repo

**This repository is public** (KAT-648 T-005, measured 2026-11-07): what it must not publish, the subscription's id and the operator's address, lives in git-ignored `*.local.tfvars`, given with `-var-file`. tcm's `docs/runbooks/staging.md` has every command, in order.

**`envs/*/terraform.tfvars` is committed; secrets are not.** Those files hold names,
regions, sizes and CIDRs, none of them secret. The one secret a root takes, an alert
webhook, arrives as `TF_VAR_alert_webhook_url`. The database administrator's password
is an ephemeral value that reaches the server and the admin vault only through
write-only arguments, so it is in neither the plan nor the state.

**A placeholder must fail, not merely look wrong.** A well-formed but fake value
otherwise plans clean, which is how a file full of placeholders gets applied by
accident. (Same lesson as Katachi's KAT-S10, where a 47-character
`CHANGE_ME_IN_PRODUCTION` placeholder passed both existing boot checks.) Each env root
has a test that reads its committed tfvars and fails unless they are refused.

**Nothing newer than a week, and nothing unpinned** (ARD-059 §2):
- **Providers:** constraints admit patches only (`~> 5.12.0`), and `.terraform.lock.hcl`, committed in every module and root, holds the macOS and Linux hashes.
- **Charts:** pinned by version and by their archive's SHA-256, checked before install.
- **Ansible:** ansible-core and its Python dependencies come from `requirements.lock`, with every hash; the collection comes from `collections.lock`.
- **GitHub Actions:** pinned by commit SHA, with a test that refuses a tag.

**`*.tfstate` is never committed, and no saved plan.** State can hold secrets in plaintext, and a plan holds
the last state too. `.gitignore` has both, and `scripts/tests/test_git_never_takes_a_plan.py` asks Git about each
file the commands on these pages write.

## Tests

```bash
for d in modules/* envs/*; do terraform -chdir=$d init -backend=false -lockfile=readonly && terraform -chdir=$d test; done
python3 -m unittest discover -s scripts/tests
python3 scripts/try_the_machine.py && python3 scripts/try_the_runner.py    # needs Docker; about eight minutes
cd ansible && ansible-lint --profile production platform.yml roles
cd ansible && ./.venv/bin/python -m unittest discover -s tests    # the edge, rendered for every inventory
```

Every module test runs against a mocked provider, so none needs a subscription.
`.github/workflows/terraform.yml` runs the first two on every push, and never applies. The third is
for a person who changed a file in `modules/way-in`: such a change makes the machine anew at the next
apply, and that machine is then signed up at GitHub again.
`.github/workflows/ansible.yml` runs the last two when a playbook changes, and never runs the
playbook itself.

## Where the reasoning lives

This repo says what exists. The product docs say why:

- `tcm/docs/ard/ARD-059-one-path-from-a-commit-to-a-cluster.md` — the path, and the line between Terraform, Ansible and the pipeline
- `tcm/docs/ard/ARD-067-the-console-is-its-own-app-and-the-internet-cannot-reach-it.md` — why the operator console has a gateway of its own and no public address
- `tcm/docs/ard/ARD-069-the-cluster-has-no-public-address.md` — why the cluster has none either, and what the small machine is for; `docs/runbooks/the-way-in.md` there is how to use it
- `tcm/docs/features/PRD-015-runtime-substrate-and-scale/KAT-648-the-product-runs-somewhere/` — the feature, its plan and its open questions
- `k8s/observability/storage-diagnostics.md` and `docs/runbooks/storage-alerts.md` (in tcm) — the storage alerts
