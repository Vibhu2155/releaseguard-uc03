# ReleaseGuard UC03 — integration and demo evidence checklist

One list of everything that must be true before the demonstration is recorded,
split into what has been **verified locally** and what still needs **real AWS
evidence**.

Legend:

- `[x]` verified locally in this repository, with the command recorded here.
- `[ ]` **pending AWS verification** — cannot be checked without the provisioned
  environment. Not claimed.
- `[~]` partially verified: the local half is done, the AWS half is not.

Repository facts this checklist is built on: CampusEvents 1.0.0, branch
`feature/application-cicd`, pipeline module `terraform/modules/pipeline`,
deployment bundle `deployment/`, measurement tool `scripts/measure_availability.py`.

---

## 1. Initial V1 production health

- [ ] `GET /health` through the ALB returns `200` and `{"status":"healthy"}`.
- [ ] `GET /version` through the ALB returns `{"version":"1.0.0","application":"CampusEvents"}`.
- [ ] `GET /` returns the CampusEvents dashboard (HTTP 200, HTML).
- [ ] The ALB target group shows both targets `healthy` in ap-south-1.
- [ ] Baseline measurement captured:
      `python scripts/measure_availability.py --duration 600 --label v1-baseline`
      → every row reports `1.0.0`, health success 100 %.
- [x] Local equivalent: the same three endpoints return the same values from
      `npm start` (`node --test` covers all three; 28/28 tests pass).

## 2. CodeConnections authorization

- [ ] The connection exists and its status is **AVAILABLE**.
- [ ] The repository owner has completed the GitHub app authorization for
      `Vibhu2155/releaseguard-uc03`.
- [ ] The pipeline's Source action can list the `main` branch.
- [x] The module consumes the connection ARN as an input and creates no
      connection of its own (`terraform/modules/pipeline/main.tf`).

## 3. IAM permissions and artifact encryption

- [ ] CodeBuild service role can read/write the artifact bucket
      (`releaseguard-artifacts-398915901504`) and write to log group
      `/releaseguard/prod/codebuild`.
- [ ] CodePipeline service role can `codestar-connections:UseConnection` on the
      **actual** connection ARN, pass the CodeBuild project role, start builds,
      and call CodeDeploy.
- [ ] The bucket policy / KMS policy permits the roles; no `AdministratorAccess`
      workaround is in use.
- [ ] Decision recorded: whether `artifact_kms_key_arn` stays `null` (AWS-managed
      defaults) or a customer-managed key is supplied.
- [x] The module declares no IAM resources; roles arrive as inputs
      (`codebuild_role_arn`, `codepipeline_role_arn`).

## 4. Terraform integration

- [ ] The root module calls `terraform/modules/pipeline` with Member 1's real
      bucket, role ARNs, connection ARN and CodeDeploy names.
- [ ] `terraform plan` shows **two** new resources and no changes to Member 1's
      shared infrastructure.
- [x] `terraform fmt -check -recursive` and `terraform validate` pass
      (Terraform 1.15.8, hashicorp/aws 6.75.0).
- [x] The module declares exactly `aws_codebuild_project` and `aws_codepipeline`;
      no S3, KMS, SNS, IAM, networking or CodeDeploy resources.

## 5. First CodeBuild execution

- [ ] A build reaches `SUCCEEDED` on `aws/codebuild/standard:7.0`.
- [ ] The log shows Node.js 22 selected by `runtime-versions`.
- [ ] `npm ci` inside `application/` succeeds.
- [ ] All 28 Linux tests pass, `0` skipped.
- [ ] `npm audit --audit-level=high` reports 0 vulnerabilities.
- [ ] Both Trivy scans run and exit 0 (vulnerability and secret).
- [ ] `release-manifest.json` is generated in the artifact.
- [x] The buildspec's phases, YAML validity and artifact configuration are
      verified locally; the staging tree is reproduced by
      `bash deployment/scripts/package_artifact.sh`.

## 6. Actual ZIP executable permissions

- [ ] In the **CodeBuild-produced** artifact, the five hook scripts plus
      `common.sh` are mode `0755`.
- [ ] `appspec.yml` is at the archive root and there is no nested ZIP.
- [ ] The CodeDeploy agent can execute the hooks from the extracted bundle.
- [x] `package_artifact.sh` sets the modes explicitly and fails if a runtime
      script is not executable; `verify_artifact.sh` enforces it on the staged
      tree and the local ZIP.
- Note: the developer checkout is a DrvFs mount where `chmod` is a no-op, so mode
  bits can only be observed in the Linux CodeBuild artifact.

## 7. Release manifest source revision

- [ ] `release-manifest.json` inside the deployed artifact carries the same
      commit as the pipeline execution's source revision
      (`CODEBUILD_RESOLVED_SOURCE_VERSION`).
- [ ] Its `version` matches `application/package.json` (`1.0.0`).
- [x] The manifest is generated from `package.json` plus git/CodeBuild metadata,
      and `verify_artifact.sh` cross-checks the version.

## 8. Mandatory manual approval

- [ ] The `ProductionApproval` stage appears on every execution.
- [ ] The Deploy stage does not start while approval is pending.
- [ ] Rejecting the approval prevents deployment.
- [x] The stage and its Manual action carry no `count`, `for_each` or `dynamic`
      wrapper, so they cannot be conditionally omitted.

## 9. Automatic source triggering

- [ ] `detect_changes` is set as intended for the demo run (default `false`).
- [ ] After V1 readiness and owner approval, a merge to `main` starts an
      execution automatically once detection is enabled.
- [x] The variable and its description are verified in `variables.tf`.

## 10. Blue-green ASG lifecycle ownership

- [ ] CodeDeploy creates and terminates the replacement (green) instances.
- [ ] The ASG does **not** independently replace instances during a deployment.
- [ ] The ALB listener / target-group switch is performed by CodeDeploy only.
- [x] No hook script touches ALB listeners, target groups or ASGs
      (`deployment/scripts/*.sh` stop at the systemd unit).

## 11. Successful V2 deployment (see `docs/release-plan.md` §2)

- [ ] V2 PR reviewed and merged; `/version` still 1.0.0 until deployed.
- [ ] Build green, approval granted, deployment `Succeeded`.
- [ ] Measurement CSV shows `1.0.0` → `2.0.0` with no failed health probes.
- [ ] The visible UI change is confirmed in a screenshot after the switch.

## 12. Controlled V3 failure and rollback (see `docs/release-plan.md` §3)

- [ ] Automatic rollback on deployment failure is **confirmed enabled** first.
- [ ] V3 build succeeds (this is a deployment-stage failure, not a build failure).
- [ ] `ValidateService` fails; the deployment is recorded as `Failed`.
- [ ] A rollback deployment exists, targets V2, and `Succeeded`.
- [ ] Deployment IDs captured for both.
- [ ] Measurement CSV contains only `2.0.0` — 3.0.0 never served traffic.
- [ ] Cleanup revert merged; `deployment/scripts/validate.sh` matches V2.

## 13. Continuous availability evidence

- [ ] Before / during / after CSVs exist for each release, with labels.
- [ ] Health and version metrics are reported separately.
- [ ] The report states that the success percentage covers only the samples sent
      and does not prove continuity between samples.
- [x] The measurement tool itself is verified against a mock server covering
      healthy, version change, 503, malformed JSON, timeout, connection refused
      and Ctrl+C (`scripts/README.md`).

## 14. CloudWatch logs, alarms and SNS evidence

- [ ] CodeBuild logs appear in `/releaseguard/prod/codebuild` (Member 1 owns the
      group and its retention).
- [ ] Application logs appear in `/releaseguard/prod/application` via the
      CloudWatch agent reading `/var/log/releaseguard/application.log`.
- [ ] At least one alarm is shown in `ALARM` and in `OK` state.
- [ ] The SNS approval notification is delivered (if `approval_sns_topic_arn` is
      supplied).
- [x] The module wires the log group name into `logs_config` without creating the
      group, and omits `notification_arn` entirely when no topic is supplied.

## 15. Cost and cleanup

- [ ] Resources that bill by the hour are inventoried (ALB, NAT, EC2, CodeBuild
      minutes, artifact storage).
- [ ] A teardown order is written down: pipeline → CodeDeploy → ASG → ALB →
      Terraform destroy of Member 1's stack.
- [ ] Deployment records and CSV evidence are exported **before** teardown.
- [ ] Nothing is left running after the demonstration.

## 16. Demo video evidence

- [ ] Screen recording covers: dashboard, `/health`, `/version`, pipeline
      execution, approval gate, V2 switch, V3 failure, rollback, final state.
- [ ] The recording shows the version changing on screen, not only in a terminal.
- [ ] Deployment IDs and the measurement summary are legible in the video.
- [ ] The recording states which parts are live AWS and which are local
      verification.

---

## Summary of current state

| Area | Local | AWS |
| --- | --- | --- |
| Application (28 tests, audit, Trivy) | verified | pending deploy |
| Deployment bundle + artifact | verified | pending real ZIP |
| Pipeline Terraform module | `validate` passed | pending `plan`/`apply` |
| Availability tooling | verified against mock | pending real ALB runs |
| V2 / V3 releases | planned only | not started |
