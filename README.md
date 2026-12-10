# ai-review-pr-yt
ai pull request for youtube sample

just a quick change 

## Azure sign-in: federated, no secrets

The workflows call the shared `terraform-pr-github-oidc.yml` and `terraform-deploy-github-oidc.yml`
and sign in to Azure as the app registration **ai-review-pr-gh-github** (client ID
`378eafbc-6ce5-49ec-96e0-648e270a8ab9`). It has no client secret: GitHub gives each job a
short-lived OIDC token, and Azure accepts it through a federated credential for that GitHub
environment. There is one credential per environment, `github-ai-review-pr-gh-<env>`, for `dev`,
`dev-plan`, `pre` and `pre-plan`, each with:
- issuer `https://token.actions.githubusercontent.com`;
- subject `repo:uncle-sola@103793153/ai-review-pr-gh@1442306622:environment:<env>`;
- audience `api://AzureADTokenExchange`.

GitHub puts the owner's and repo's immutable IDs in the subject. The plain
`repo:uncle-sola/ai-review-pr-gh:...` form doesn't match: the sign-in fails with AADSTS700213.

Each environment has the variables `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID`
(IDs, not secrets) alongside `STATE_*`. The only secret is the repo-level `CLAUDE_API_KEY`, for the
AI review.

The identity can't grant roles to itself, so they are granted outside Terraform by
[scripts/setup-github-identity.sh](scripts/setup-github-identity.sh): Contributor on the
`<env>-alp-uks-rg` resource group, the custom EOB Resource Group Writer role to create it, and the
state roles. Run it as someone who can assign roles (done for dev and pre):

```bash
./scripts/setup-github-identity.sh                   # dev
ENVIRONMENT=pre ./scripts/setup-github-identity.sh   # pre
```

**Run it again after every teardown of the resource group** (portal, `az group delete` or
`./scripts/tf.sh destroy`): deleting the group deletes the role assignments on it. The script
recreates the empty group, imports it into the state if needed and re-grants the roles.
