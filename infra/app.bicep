targetScope = 'resourceGroup'

@description('Lowercase, globally unique App Service name; also used as the PostgreSQL Entra principal name.')
param appName string
param databaseName string
param postgresServerName string
@description('Resource group containing the shared App Service plan and PostgreSQL server.')
param sharedResourceGroupName string
@description('Resource ID of the shared Linux App Service plan.')
param planResourceId string
@description('Place the web app in the shared resource group when cross-resource-group plans are unavailable.')
param planInSameGroup bool = false
param location string = resourceGroup().location

module webApp './webapp.bicep' = {
  name: 'create-${appName}-webapp'
  scope: resourceGroup(planInSameGroup ? sharedResourceGroupName : resourceGroup().name)
  params: {
    appName: appName
    location: location
    planResourceId: planResourceId
    postgresServerName: postgresServerName
    databaseName: databaseName
  }
}

module database './database.bicep' = {
  name: 'create-${appName}-database'
  scope: resourceGroup(sharedResourceGroupName)
  params: {
    postgresServerName: postgresServerName
    databaseName: databaseName
    appName: appName
    appOutboundIpAddresses: split(webApp.outputs.possibleOutboundIpAddresses, ',')
  }
}

output webAppName string = webApp.outputs.name
output webAppUrl string = webApp.outputs.url
output managedIdentityPrincipalId string = webApp.outputs.principalId
output databaseName string = database.outputs.name
