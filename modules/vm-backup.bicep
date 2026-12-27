// vm-backup.bicep
// Recovery Services vault + daily VM backup using the vault's built-in DefaultPolicy
// (one backup a day, 30 days retention).
//
// SANDBOX NOTE: soft delete is switched OFF so the teardown can delete the vault immediately.
// In production leave soft delete ON (the Azure default) - it is your protection against
// someone (or a compromised identity) deleting backups.

param name string

param location string = resourceGroup().location

@description('Name of the VM to protect (in this resource group).')
param vmName string

@description('Sandbox = Disabled so the vault can be deleted at teardown. Production = Enabled.')
@allowed([
  'Enabled'
  'Disabled'
])
param softDeleteState string = 'Disabled'

param tags object = {}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' existing = {
  name: vmName
}

resource vault 'Microsoft.RecoveryServices/vaults@2024-04-01' = {
  name: 'rsv-${name}'
  location: location
  tags: tags
  sku: {
    name: 'RS0'
    tier: 'Standard'
  }
  properties: {
    publicNetworkAccess: 'Enabled'
    securitySettings: {
      softDeleteSettings: {
        softDeleteState: softDeleteState
        softDeleteRetentionPeriodInDays: 14
      }
    }
  }
}

var container = 'iaasvmcontainer;iaasvmcontainerv2;${resourceGroup().name};${vmName}'
var item = 'vm;iaasvmcontainerv2;${resourceGroup().name};${vmName}'

resource protectedVm 'Microsoft.RecoveryServices/vaults/backupFabrics/protectionContainers/protectedItems@2024-04-01' = {
  name: '${vault.name}/Azure/${container}/${item}'
  properties: {
    protectedItemType: 'Microsoft.Compute/virtualMachines'
    policyId: '${vault.id}/backupPolicies/DefaultPolicy'
    sourceResourceId: vm.id
  }
}

output vaultName string = vault.name
output vaultId string = vault.id
