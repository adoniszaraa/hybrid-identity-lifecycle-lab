[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Suffix = 'zaraainc.com',
    [string]$SearchBase = "OU=Users,OU=Zaraa Health,$((Get-ADDomain).DistinguishedName)"
)

$users = Get-ADUser -Filter * -SearchBase $SearchBase -Properties UserPrincipalName |
    Where-Object { $_.UserPrincipalName -notlike "*@$Suffix" }

$report = foreach ($u in $users) {
    $newUpn = "$($u.SamAccountName)@$Suffix"
    if ($PSCmdlet.ShouldProcess($u.SamAccountName, "UPN $($u.UserPrincipalName) -> $newUpn")) {
        Set-ADUser $u -UserPrincipalName $newUpn
    }
    [pscustomobject]@{ User = $u.SamAccountName; OldUpn = $u.UserPrincipalName; NewUpn = $newUpn }
}

$report | Format-Table -AutoSize