# Deployment Recovery: 2026-12-17

## Outcome

The three reported deployment failures have been recovered, and the authorized
full deployment has completed. The full live baseline passed VPN, BGP,
private-probe, and effective-inspection-route gates. Firewall log correlation
passed, and the final full Terraform plan reported zero changes.

The initial scoped recovery preserved all VMs, gateways, firewalls, and public
IPs. The subsequently authorized full deployment replaced eight probe VMs and
their extensions, replaced two case-only subnet associations, and resized the
two regional gateways. Firewall and public-IP identities were preserved.

## Findings And Actions

- Azure Activity Log showed GatewaySubnet association requests failing with
  `RetryableError` / `ReferencedResourceNotProvisioned` while `Onprem-VNG-001`
  was `Updating`. An explicit gateway dependency was added to
  `azurerm_subnet_route_table_association.additional_gateway` in
  `additional-network.tf`. The separate client-side lost-response symptom was
  not independently attributed to a proxy or network fault.
- Both regional Basic firewalls existed in Azure in `Failed` state, without
  data-plane private IP addresses, but were absent from Terraform state. Their
  policies, rule groups, public IPs, and subnets were provisioned successfully.
  No relevant active Service Health incident was returned. Resource Health
  initially reported `Unknown` for both firewalls.
- Microsoft's documented same-configuration `az network firewall update`
  recovery succeeded for each regional firewall. East US 2 now has private IP
  `10.36.0.68`; Central US has private IP `10.37.1.68`. Their Basic SKU,
  public IPs, policies, and resource identities were preserved. The underlying
  cause of the original generic server errors remains unproven.
- Temporary declarative import blocks reconciled both firewalls together.
  Sequential CLI import was blocked by output evaluation against an incomplete
  resource collection. The temporary blocks were removed after reconciliation.
- A reviewed, exceptional scoped Terraform recovery plan imported the two
  firewalls and created only the missing GatewaySubnet association:
  `2 imported, 1 added, 0 changed, 0 destroyed`. This was not a full deployment.
- Azure confirmed GatewaySubnet provisioning `Succeeded`, the intended
  `Onprem-VN-HUB-001-hybrid-rt` attachment, no NSG, and enabled BGP propagation.
  The table routes only `10.100.20.0/24` and `10.150.0.0/16` to `10.100.0.68`.
- A full refresh-only Terraform plan/apply updated state and the validation
  manifest from schema 2 to schema 3 without changing Azure resources.

## Verification

- `terraform validate`: passed.
- `terraform fmt -check -recursive`: passed.
- Existing mocked Terraform suite: 29 passed, 0 failed. Temporary live import
  blocks must be absent when running these mock-provider tests.
- Live route-only baseline through `scripts/Test-Lab.ps1 -Mode Routes`: passed.
  Evidence records `completed_successfully=true` and `route_gate_passed=true`.
- Four on-premises BGP peers were connected. Learned routes included both
  regional `/16` summaries, without regional spoke-prefix leakage. The harness
  also checked the direct connection inventory and route advertisements.
- After the resumed full deployment, `scripts/Test-Lab.ps1 -Mode All -Scenario
  baseline` passed from `2026-12-17T18:02:52Z` to `2026-12-17T18:06:14Z`.
  Evidence records `completed_successfully=true`, `route_gate_passed=true`,
  `private_probes_passed=true`, and `effective_inspection_routes_passed=true`.
  All eight replacement probes participated in the private data-plane checks.
- Log Analytics correlation used the same baseline time window and matched
  TCP/8080 five-tuples at both regional firewalls for all 18 directed
  cross-region probe pairs. All 24 directed hybrid probe pairs had allowed
  flows at the on-premises firewall. The correlated set contained 42 allowed
  flows, zero uncorrelated flows, and zero denied flows.
- The final fresh full Terraform plan returned detailed exit code `0`, with
  zero resource changes: `No changes. Your infrastructure matches the
  configuration.`

## Resumed Full Deployment

The user authorized resuming the full deployment. A fresh reviewed plan contained:

- 24 creates: eight regional route tables, eight regional subnet associations,
  and eight diagnostic settings left pending by the earlier partial deployment.
- 18 replacements: eight probe VMs for OS-disk storage type
  `Standard_LRS` -> `StandardSSD_LRS`, their eight extensions, and two
  on-premises spoke associations whose subnet IDs differ only by casing.
- Two regional gateway updates: live `VpnGw1AZ` -> configured `VpnGw2AZ`.

- The first full apply completed the regional route tables and associations,
  both case-only on-premises association replacements, the two regional gateway
  resizes, and two Route Server diagnostic settings. Azure confirmed both
  regional gateways `Succeeded` at `VpnGw2AZ`.
- That apply stopped because Azure rejected deletion of extensions on the eight
  deallocated probes (`409 OperationNotAllowed`), and six diagnostic settings
  already existed outside Terraform state.
- The partial state was backed up. All eight existing probes were started and
  verified running. The six diagnostic settings were checked against their
  target resources and Log Analytics destination, then imported without deletion.
- A fresh continuation plan contained only the approved eight VM and eight
  extension replacements. Its apply succeeded:
  `16 added, 0 changed, 16 destroyed`.
- The full live baseline, exact-flow firewall log correlation, and final
  no-drift Terraform plan all passed. All eight probe VMs remain running and
  continue to incur compute charges; no deallocation was requested.

Do not reuse any earlier deployment or continuation plan after its apply.
No fault-injection testing was performed.

## Local Evidence

State/configuration backups, plans, Activity Log extracts, apply logs, and live
route validation evidence are stored outside the repository at:

```text
C:\Users\johnserban\AppData\Local\AVSRouteMaps\recovery\20261217T093855
```

Full-deployment plans, import/apply logs, post-apply state, the current manifest,
and the full baseline evidence are stored at:

```text
C:\Users\johnserban\AppData\Local\AVSRouteMaps\deployment\20261217T102759
```

The full baseline evidence is
`validation\20261217T180252407Z-baseline.json` in that deployment directory.
The firewall correlation query and results are `firewall-correlation-query.json`
and `firewall-correlation.json`; the final drift check is recorded in
`final-verification-plan.log` and `final-verification.tfplan`.
Both directories contain sensitive Terraform state and plans. Do not commit or
share them unredacted. The original failure correlation ID was
`ee0ba141-1510-9d4d-a7ce-4c22af8cabef`.

Recovery reference: [Microsoft firewall recovery guidance](https://learn.microsoft.com/troubleshoot/azure/firewall/troubleshoot-common-issues).
