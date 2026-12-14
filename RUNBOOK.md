# Deploy and restore spike runbook

Run these commands in PowerShell with Azure CLI signed in to the intended subscription. Replace the email address with a real alert recipient. No secrets are stored in this repository or GitHub.

Complete the [prerequisites in the README](README.md#prerequisites) before continuing.

## 1. Create the resource groups and deploy shared resources

```powershell
$location = "uksouth"
$subscriptionId = az account show --query id -o tsv
$tenantId = az account show --query tenantId -o tsv
$sharedResourceGroup = "spike-shared-rg"
$appResourceGroup = "spike-deploy-rg"
$serverName = "spike-deploy-pg-$($subscriptionId.Substring(0, 8))"
$postgresAdministratorName = az ad signed-in-user show --query userPrincipalName -o tsv
$postgresAdministratorObjectId = az ad signed-in-user show --query id -o tsv
$planInSameGroup = $false
$budgetAlertEmail = "you@example.com"

az group create --name $sharedResourceGroup --location $location
az group create --name $appResourceGroup --location $location

az deployment group create `
  --resource-group $sharedResourceGroup `
  --name shared `
  --template-file ./infra/shared.bicep `
  --parameters postgresServerName=$serverName `
    postgresAdministratorName=$postgresAdministratorName `
    postgresAdministratorObjectId=$postgresAdministratorObjectId `
    budgetAlertEmail=$budgetAlertEmail

$planResourceId = az deployment group show `
  --resource-group $sharedResourceGroup `
  --name shared `
  --query properties.outputs.planResourceId.value -o tsv
Write-Host "Plan resource ID: $planResourceId"
```

The PostgreSQL server uses the smallest Burstable `Standard_B1ms` SKU, PostgreSQL 17, 32 GB storage, 30-day backups, and Microsoft Entra authentication only. The Log Analytics daily cap defaults to 0.1 GB. The monthly budget defaults to 100 in the subscription currency and alerts at 80%; it is scoped to the shared resource group and is alert-only. Check actual charges early in the cost review. The app deployment adds PostgreSQL firewall rules for the web app's outbound IPs so it can reach the public server; re-deploy if those IPs change.

The Bicep resource types for budgets and PostgreSQL database/administrator child resources do not expose a tags property. The `app=shared` tag is applied to the taggable shared plan, server, and workspace; the web app receives `app=<appName>`.

## 2. Create the GitHub OIDC app and grant deployment access

Create an Entra app registration and its service principal. Its federated credential trusts only pushes that run in this repository's `production` environment:

```powershell
$clientId = az ad app create --display-name "spike-deploy-github-actions" --query appId -o tsv
az ad sp create --id $clientId
$federatedCredential = @{
  name = "github-production"
  issuer = "https://token.actions.githubusercontent.com"
  subject = "repo:Hsenrab/spike-deploy:environment:production"
  audiences = @("api://AzureADTokenExchange")
} | ConvertTo-Json -Compress
$federatedCredentialFile = Join-Path ([System.IO.Path]::GetTempPath()) "spike-deploy-federated-credential.json"
$federatedCredential | Set-Content -Path $federatedCredentialFile -Encoding ASCII
az ad app federated-credential create --id $clientId --parameters $federatedCredentialFile
Remove-Item $federatedCredentialFile

$appScope = az group show --name $appResourceGroup --query id -o tsv
$servicePrincipalObjectId = az ad sp show --id $clientId --query id -o tsv
az role assignment create `
  --assignee-object-id $servicePrincipalObjectId `
  --assignee-principal-type ServicePrincipal `
  --role Contributor `
  --scope $appScope
```

The workflow also creates the app's PostgreSQL database through a resource-group-scoped Bicep module and associates the web app with the shared App Service plan. Grant only deployment, plan join/read, server read, and database/firewall operations below; it does not need Contributor on the shared group or server:

```powershell
$sharedScope = az group show --name $sharedResourceGroup --query id -o tsv
$sharedRole = "Spike Deploy Shared Database Writer"
$roleDefinition = @"
{
  "Name": "$sharedRole",
  "IsCustom": true,
  "Description": "Deploy app database/firewall resources and read/join the shared server and App Service plan.",
  "Actions": [
    "Microsoft.Resources/deployments/*",
    "Microsoft.Web/serverfarms/read",
    "Microsoft.Web/serverfarms/join/action",
    "Microsoft.DBforPostgreSQL/flexibleServers/read",
    "Microsoft.DBforPostgreSQL/flexibleServers/databases/read",
    "Microsoft.DBforPostgreSQL/flexibleServers/databases/write",
    "Microsoft.DBforPostgreSQL/flexibleServers/firewallRules/read",
    "Microsoft.DBforPostgreSQL/flexibleServers/firewallRules/write"
  ],
  "NotActions": [],
  "AssignableScopes": ["$sharedScope"]
}
"@
$roleDefinitionFile = Join-Path ([System.IO.Path]::GetTempPath()) "spike-deploy-shared-role.json"
$roleDefinition | Set-Content -Path $roleDefinitionFile -Encoding ASCII
az role definition create --role-definition $roleDefinitionFile
Remove-Item $roleDefinitionFile
az role assignment create `
  --assignee-object-id $servicePrincipalObjectId `
  --assignee-principal-type ServicePrincipal `
  --role $sharedRole `
  --scope $sharedScope
```

Role definitions and assignments may take several minutes to propagate. Your account must be allowed to create the app registration and assign roles. If the role definition already exists, reuse it and create only the role assignment.

## 3. Create the `production` environment and set variables

In this repository, open **Settings → Environments → New environment**, name it `production`, and under **Deployment branches and tags** select **Selected branches and tags**, then allow only the `main` branch. This restriction is required because the federated credential trusts the environment and does not independently limit the branch. Add these **variables** (not secrets):

| Variable | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | `$clientId` |
| `AZURE_TENANT_ID` | `$tenantId` |
| `AZURE_SUBSCRIPTION_ID` | `$subscriptionId` |
| `APP_RESOURCE_GROUP` | `spike-deploy-rg` |
| `SHARED_RESOURCE_GROUP` | `spike-shared-rg` |
| `POSTGRES_SERVER_NAME` | `$serverName` |
| `APP_NAME` | `spike-deploy-demo` (must be globally unique) |
| `DATABASE_NAME` | `spike_deploy` |
| `PLAN_RESOURCE_ID` | `$planResourceId` |
| `PLAN_IN_SAME_GROUP` | `$planInSameGroup` (`false`, or `true` if using the fallback below) |

If a web app cannot use a plan in another resource group, set `$planInSameGroup = $true` before continuing and use `true` for the `PLAN_IN_SAME_GROUP` environment variable. The Bicep module will then put the web app in the shared group alongside the plan; the database module still targets the shared server. In that case the app resource group remains the deployment target, but the web app itself is in the shared group.

When using that fallback, additionally assign a custom role containing `Microsoft.Resources/deployments/*` and `Microsoft.Web/sites/*` at the shared resource-group scope. Those operations are needed only to deploy the web app there; do not grant shared-group Contributor.

```powershell
$sharedWebRole = "Spike Deploy Shared Web App Writer"
$sharedWebRoleDefinition = @"
{
  "Name": "$sharedWebRole",
  "IsCustom": true,
  "Description": "Deploy the fallback web app in the shared resource group.",
  "Actions": [
    "Microsoft.Resources/deployments/*",
    "Microsoft.Web/sites/*",
    "Microsoft.Web/serverfarms/read",
    "Microsoft.Web/serverfarms/join/action"
  ],
  "NotActions": [],
  "AssignableScopes": ["$sharedScope"]
}
"@
$sharedWebRoleDefinitionFile = Join-Path ([System.IO.Path]::GetTempPath()) "spike-deploy-shared-web-role.json"
$sharedWebRoleDefinition | Set-Content -Path $sharedWebRoleDefinitionFile -Encoding ASCII
az role definition create --role-definition $sharedWebRoleDefinitionFile
Remove-Item $sharedWebRoleDefinitionFile
az role assignment create `
  --assignee-object-id $servicePrincipalObjectId `
  --assignee-principal-type ServicePrincipal `
  --role $sharedWebRole `
  --scope $sharedScope
```

## 4. Create the app identity as a PostgreSQL user

First deploy `infra/app.bicep` once from PowerShell, before the first workflow run, to create the database and system-assigned identity. This is required because the first App Service start runs migrations and the identity must already be authorized:

```powershell
$appName = "spike-deploy-demo"
$databaseName = "spike_deploy"
az deployment group create `
  --resource-group $appResourceGroup `
  --template-file ./infra/app.bicep `
  --name app `
  --parameters appName=$appName `
    databaseName=$databaseName `
    postgresServerName=$serverName `
    sharedResourceGroupName=$sharedResourceGroup `
    planResourceId=$planResourceId `
    planInSameGroup=$planInSameGroup
```

Run this on your laptop. Temporarily allow the operator's current public IPv4 address through the server firewall. Remove the rule after provisioning, including if the query fails:

```powershell
Get-Command az, psql -ErrorAction Stop | Out-Null
$operatorIp = (Invoke-RestMethod -Uri "https://api.ipify.org").Trim()
$provisioningRule = "operator-provisioning"
az postgres flexible-server firewall-rule create `
  --resource-group $sharedResourceGroup `
  --server-name $serverName `
  --name $provisioningRule `
  --start-ip-address $operatorIp `
  --end-ip-address $operatorIp
Start-Sleep -Seconds 120
try {
  $env:PGPASSWORD = az account get-access-token --resource-type oss-rdbms --query accessToken -o tsv
  psql --set ON_ERROR_STOP=1 "host=$serverName.postgres.database.azure.com port=5432 dbname=postgres user=$postgresAdministratorName sslmode=require" `
    -c "SELECT * FROM pgaadauth_create_principal('$appName', false, false);"
  if ($LASTEXITCODE -ne 0) { throw "Database identity provisioning failed" }
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  az postgres flexible-server firewall-rule delete `
    --resource-group $sharedResourceGroup `
    --server-name $serverName `
    --name $provisioningRule `
    --yes
}
```

This authorizes the web app's system-assigned managed identity without a database password. Keep the token only in the temporary process environment; do not save or print it. If the laptop's public IP changes, recreate the temporary rule with its current address.

## 5. Push to `main` and watch deployment

Commit and push the app changes to `main`. In **Actions → Deploy**, watch the run. Before deploying, the workflow checks that the PostgreSQL server is `Ready` and records the current UTC time in the job summary as this deployment's restore point. If the check fails or the server is not ready, the deployment stops. App Service runs `python manage.py migrate --noinput` in its startup command after the code package is deployed and before Gunicorn starts. This keeps migrations in the app release, but means a migration/startup failure prevents the new app from becoming healthy.

## 6. Prove a failed readiness check stops deployment

Temporarily change the production environment variable `POSTGRES_SERVER_NAME` to a deliberately nonexistent name, then push a harmless commit to `main`. Confirm **Check PostgreSQL readiness and record restore point** fails and that **Deploy app infrastructure** does not run. Restore the correct variable and use **Re-run all jobs** on that failed workflow. Do not leave the bad variable set.

## 7. Restore test and timing

Use the UTC restore point recorded in the successful deployment's **Actions → Deploy** job summary. Run this on your laptop. Restore to a new server name, then measure how long the command takes:

```powershell
Get-Command az, psql -ErrorAction Stop | Out-Null
$restoreName = "spike-deploy-restore-$((Get-Date).ToUniversalTime().ToString('yyyyMMddHHmm'))"
$restoreTime = "<UTC restore point from the job summary>"
$restoreStarted = Get-Date
az postgres flexible-server restore `
  --resource-group $sharedResourceGroup `
  --name $restoreName `
  --source-server $serverName `
  --restore-time $restoreTime
if ($LASTEXITCODE -ne 0) { throw "Restore failed" }
$restoreElapsed = (Get-Date) - $restoreStarted
Write-Host "Restore elapsed: $($restoreElapsed.ToString())"
```

After Azure reports the new server ready, confirm its Entra administrator/auth settings and query `pg_database` on the restored server to verify `spike_deploy` exists. Record the restore duration and whether the identity/principal setup was preserved. A restored copy is separate from the live server; do not repoint the app for this test. Delete the restored server straight after the test.

Temporarily allow the laptop's current public IPv4 address through the restored server's firewall, wait for the rule to propagate, then remove it after the query:

```powershell
$operatorIp = (Invoke-RestMethod -Uri "https://api.ipify.org").Trim()
$restoreFirewallRule = "operator-restore"
try {
  az postgres flexible-server firewall-rule create `
    --resource-group $sharedResourceGroup `
    --server-name $restoreName `
    --name $restoreFirewallRule `
    --start-ip-address $operatorIp `
    --end-ip-address $operatorIp
  Start-Sleep -Seconds 120
  try {
    $env:PGPASSWORD = az account get-access-token --resource-type oss-rdbms --query accessToken -o tsv
    psql --set ON_ERROR_STOP=1 "host=$restoreName.postgres.database.azure.com port=5432 dbname=postgres user=$postgresAdministratorName sslmode=require" `
      -c "SELECT datname FROM pg_database WHERE datname = 'spike_deploy';"
    if ($LASTEXITCODE -ne 0) { throw "Restore database query failed" }
  } finally {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    az postgres flexible-server firewall-rule delete `
      --resource-group $sharedResourceGroup `
      --server-name $restoreName `
      --name $restoreFirewallRule `
      --yes
  }
} finally {
  az postgres flexible-server delete `
    --resource-group $sharedResourceGroup `
    --name $restoreName `
    --yes
}
```

## 8. Check cost

In the Azure portal open **Cost Management + Billing → Cost analysis**, select the subscription and the current month, then filter/group by the shared and app resource groups to see the estimate for shared resources plus one app. The shared-resource-group budget does not include app-group spending; budgets alert only and do not stop resources.

## 9. Clean up

After recording results, delete the app and shared groups, then the Entra app registration:

```powershell
az group delete --name $appResourceGroup --yes --no-wait
az group delete --name $sharedResourceGroup --yes --no-wait
az ad app delete --id $clientId
```

Also delete the restored server if it was created in another group. Confirm both resource-group deletions finish; deleting the app registration removes its service principal and federated credential.
