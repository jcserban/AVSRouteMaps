[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()][string]$PlanPath = 'reviewed.tfplan',
    [string[]]$TerraformArguments = @()
)

$ErrorActionPreference = 'Stop'
Get-Command terraform -ErrorAction Stop | Out-Null
$originalPassword = $env:TF_VAR_validation_admin_password
$securePassword = $null

Push-Location (Split-Path $PSScriptRoot -Parent)
try {
    if ([string]::IsNullOrEmpty($originalPassword)) {
        $securePassword = Read-Host 'Windows lab administrator password (12-123 characters)' -AsSecureString
        $env:TF_VAR_validation_admin_password = [Net.NetworkCredential]::new('', $securePassword).Password
    }

    & terraform plan "-out=$PlanPath" @TerraformArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Terraform plan failed (exit code $LASTEXITCODE)."
    }
}
finally {
    $env:TF_VAR_validation_admin_password = $originalPassword
    if ($null -ne $securePassword) {
        $securePassword.Dispose()
    }
    Pop-Location
}
