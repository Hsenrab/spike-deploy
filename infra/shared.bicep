@description('Globally unique PostgreSQL flexible server name.')
param postgresServerName string
@description('User principal name of the Microsoft Entra administrator.')
param postgresAdministratorName string
@description('Object ID of the Microsoft Entra administrator.')
param postgresAdministratorObjectId string
@description('Email address for the monthly budget alert.')
param budgetAlertEmail string
param location string = resourceGroup().location
param tenantId string = subscription().tenantId
param administratorLogin string = 'spikeadmin'
param logAnalyticsDailyQuotaGb any = json('0.1')
param budgetAmount int = 100
param budgetStartDate string = utcNow('yyyy-MM-01')

var sharedTags = {
  app: 'shared'
}

resource plan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: 'spike-shared-plan'
  location: location
  kind: 'linux'
  sku: {
    name: 'B1'
    tier: 'Basic'
    capacity: 1
  }
  properties: {
    reserved: true
  }
  tags: sharedTags
}

resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2024-08-01' = {
  name: postgresServerName
  location: location
  sku: {
    name: 'Standard_D2s_v3'
    tier: 'GeneralPurpose'
  }
  properties: {
    version: '17'
    administratorLogin: administratorLogin
    storage: {
      storageSizeGB: 32
      autoGrow: 'Disabled'
    }
    backup: {
      backupRetentionDays: 30
      geoRedundantBackup: 'Disabled'
    }
    authConfig: {
      activeDirectoryAuth: 'Enabled'
      passwordAuth: 'Disabled'
      tenantId: tenantId
    }
    network: {
      publicNetworkAccess: 'Enabled'
    }
  }
  tags: sharedTags
}

resource postgresAdministrator 'Microsoft.DBforPostgreSQL/flexibleServers/administrators@2024-08-01' = {
  parent: postgres
  name: postgresAdministratorObjectId
  properties: {
    principalName: postgresAdministratorName
    principalType: 'User'
    tenantId: tenantId
  }
}

resource workspace 'Microsoft.OperationalInsights/workspaces@2022-10-01' = {
  name: 'spike-shared-logs'
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
    workspaceCapping: {
      dailyQuotaGb: logAnalyticsDailyQuotaGb
    }
  }
  tags: sharedTags
}

resource monthlyBudget 'Microsoft.Consumption/budgets@2023-05-01' = {
  name: 'spike-shared-monthly-budget'
  scope: resourceGroup()
  properties: {
    category: 'Cost'
    amount: budgetAmount
    timeGrain: 'Monthly'
    timePeriod: {
      startDate: budgetStartDate
      endDate: '2035-12-31'
    }
    notifications: {
      eightyPercent: {
        enabled: true
        operator: 'GreaterThan'
        threshold: 80
        contactEmails: [
          budgetAlertEmail
        ]
      }
    }
  }
}

output planResourceId string = plan.id
output postgresServerName string = postgres.name
output postgresHost string = '${postgres.name}.postgres.database.azure.com'
output logAnalyticsWorkspaceId string = workspace.id
