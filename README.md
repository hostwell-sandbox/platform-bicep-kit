# platform-bicep-kit

Shared, versioned Bicep modules for every customer app, plus the one-off platform bootstrap.

- `modules/` - building blocks, published to the private registry as `br/kit:<name>:<version>`
- `bootstrap/` - subscription-level setup (RGs, ACR, GitHub identities, roles, budget)
- `scripts/gate-test.sh` - Day 1 "can this subscription do what we need?" check
- `scripts/bootstrap.sh` - deploys bootstrap + configures GitHub environments/variables
- `scripts/protect-main.sh` - branch protection on all repos
- `scripts/teardown.sh` - deletes everything

Release a new module version: PR -> merge -> `git tag v0.2.0 && git push origin v0.2.0`.
Published versions are immutable by convention: never re-publish an existing tag.
