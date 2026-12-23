<#
Note: Script is read-only: changes nothing in AD. Safe to run every day.
.Examples:
    .\Script-ZaraaAccessAudit.ps1
    .\Script-ZaraaAccessAudit.ps1 -StaleDays 0    # lab demo: treat never-used accounts as stale
#>
[CmdletBinding()]
param(
    [int]    $StaleDays   = 90,
    [string] $RoleMapPath = "$PSScriptRoot\..\config\role-map.csv",
    [string] $ReportPath  = "$PSScriptRoot\..\reports"
)

$domainDN   = (Get-ADDomain).DistinguishedName
$rootOU     = "OU=Zaraa Health,$domainDN"
$usersOU    = "OU=Users,$rootOU"
$adminOU    = "OU=Accounts,OU=Admin,$rootOU"
$serviceOU  = "OU=Service Accounts,$rootOU"
$disabledOU = "OU=Disabled,$rootOU"
$roleOU     = "OU=Role,OU=Groups,$rootOU"
$dlOU       = "OU=Domain Local,OU=Groups,$rootOU"
$cutoff     = (Get-Date).AddDays(-$StaleDays)
$roleMap    = Import-Csv $RoleMapPath
$findings   = [System.Collections.Generic.List[object]]::new()

function Add-Finding ([string] $Check, [string] $Severity, [string] $Object, [string] $Detail, [string] $Remediation) {
    $findings.Add([pscustomobject]@{
        Severity    = $Severity
        Check       = $Check
        Object      = $Object
        Detail      = $Detail
        Remediation = $Remediation
    })
}

function Test-Stale ($Object) {
    if ($Object.LastLogonDate) { $Object.LastLogonDate -lt $cutoff } else { $Object.whenCreated -lt $cutoff }
}

function Format-LastLogon ($Object) {
    if ($Object.LastLogonDate) { $Object.LastLogonDate.ToString('yyyy-MM-dd') } else { 'never' }
}

# 1. Elevated Privileged access: members of built-in admin groups whose account is not a dedicated admin account
$privilegedGroups = 'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators',
                    'Account Operators', 'Backup Operators', 'Server Operators'
foreach ($groupName in $privilegedGroups) {
    $members = Get-ADGroupMember -Identity $groupName -Recursive | Where-Object { $_.objectClass -eq 'user' }
    foreach ($m in $members) {
        $account = Get-ADUser -Identity $m.SID
        if ($account.DistinguishedName -notlike "*,$adminOU") {
            Add-Finding 'Privileged access' 'High' $account.SamAccountName `
                "Member of $groupName (directly or nested), account is outside Admin\Accounts" `
                'Remove the membership, or move admin duties to a separate adm- account in Admin\Accounts'
        }
    }
}

# 2. Password policy exceptions (domain-wide, enabled accounts only)
$exceptions = Get-ADUser -Filter 'Enabled -eq $true' -Properties PasswordNeverExpires, PasswordNotRequired |
    Where-Object { $_.PasswordNeverExpires -or $_.PasswordNotRequired }
foreach ($u in $exceptions) {
    $flags = @()
    if ($u.PasswordNeverExpires) { $flags += 'PasswordNeverExpires' }
    if ($u.PasswordNotRequired)  { $flags += 'PasswordNotRequired' }

    if ($u.DistinguishedName -like "*,$serviceOU") {
        Add-Finding 'Password policy exception' 'Medium' $u.SamAccountName ($flags -join ', ') `
            'Replace with a gMSA, or document the exception with an owner and review date'
    }
    else {
        Add-Finding 'Password policy exception' 'High' $u.SamAccountName ($flags -join ', ') `
            "Set-ADUser $($u.SamAccountName) -PasswordNeverExpires `$false -PasswordNotRequired `$false"
    }
}

# 3 and 4. Role drift and AGDLP violations, checked against roles
$activeUsers = Get-ADUser -SearchBase $usersOU -Filter 'Enabled -eq $true' -Properties Department, Title, MemberOf
foreach ($user in $activeUsers) {
    $match    = $roleMap | Where-Object { $_.Department -eq $user.Department -and $_.Title -eq $user.Title }
    $expected = @(if ($match) { $match.Groups -split ';' })
    $groups   = @($user.MemberOf | ForEach-Object { Get-ADGroup -Identity $_ })
    $actual   = @($groups | Where-Object { $_.DistinguishedName -like "*,$roleOU" } | ForEach-Object { $_.Name })
    $extra    = @($actual   | Where-Object { $_ -notin $expected })
    $missing  = @($expected | Where-Object { $_ -notin $actual })
    $direct   = @($groups   | Where-Object { $_.DistinguishedName -like "*,$dlOU" })

    if (-not $match) {
        Add-Finding 'Role drift' 'Medium' $user.SamAccountName "No role-map entry for $($user.Department) / $($user.Title)" `
            'Add the role to role-map.csv, or correct the department and title in HR'
    }
    foreach ($g in $extra) {
        Add-Finding 'Role drift' 'Medium' $user.SamAccountName "In $g, which the role map does not grant to $($user.Title)" `
            "Remove from $g, or update role-map.csv if this access is now part of the role"
    }
    foreach ($g in $missing) {
        Add-Finding 'Role drift' 'Low' $user.SamAccountName "Missing $g, which the role map requires" `
            'Re-run Script-ZaraaJML.ps1, or add the membership'
    }
    foreach ($g in $direct) {
        Add-Finding 'AGDLP violation' 'High' $user.SamAccountName "Direct member of domain local group $($g.Name)" `
            'Remove the direct membership and grant access through a role group'
    }
}

# 5. Stale user accounts
$staleUsers = Get-ADUser -SearchBase $usersOU -Filter 'Enabled -eq $true' -Properties LastLogonDate, whenCreated |
    Where-Object { Test-Stale $_ }
foreach ($u in $staleUsers) {
    Add-Finding 'Stale user' 'Medium' $u.SamAccountName "Last logon: $(Format-LastLogon $u)" `
        'Confirm with the manager and HR, then disable through the JML leaver process'
}

# 6. Leaver hygiene: disabled accounts that still hold groups, or sit outside the Disabled OU
$disabledUsers = Get-ADUser -SearchBase $rootOU -Filter 'Enabled -eq $false' -Properties MemberOf
foreach ($u in $disabledUsers) {
    if ($u.MemberOf) {
        Add-Finding 'Leaver hygiene' 'Medium' $u.SamAccountName "Disabled but still in $(@($u.MemberOf).Count) group(s)" `
            'Save the memberships, then remove them'
    }
    if ($u.DistinguishedName -notlike "*,$disabledOU") {
        Add-Finding 'Leaver hygiene' 'Low' $u.SamAccountName 'Disabled but not in the Disabled OU' `
            'Move to Disabled\Users so retention and sync scoping apply'
    }
}

# 7. Empty groups
$emptyGroups = Get-ADGroup -SearchBase "OU=Groups,$rootOU" -Filter * -Properties Members | Where-Object { -not $_.Members }
foreach ($g in $emptyGroups) {
    Add-Finding 'Empty group' 'Low' $g.Name 'Group has no members' 'Confirm it is still needed; delete it or document why it stays'
}

# 8. Stale computers
$staleComputers = Get-ADComputer -SearchBase "OU=Workstations,$rootOU" -Filter 'Enabled -eq $true' -Properties LastLogonDate, whenCreated |
    Where-Object { Test-Stale $_ }
foreach ($c in $staleComputers) {
    Add-Finding 'Stale computer' 'Low' $c.Name "Last logon: $(Format-LastLogon $c)" `
        'Confirm the device is retired, then disable it and move it to Disabled\Computers'
}

# ---------- Reports ----------
New-Item -ItemType Directory -Path $ReportPath -Force | Out-Null
$stamp    = Get-Date -Format 'yyyyMMdd-HHmm'
$csvPath  = Join-Path $ReportPath "access-audit-$stamp.csv"
$htmlPath = Join-Path $ReportPath "access-audit-$stamp.html"

$rank    = @{ High = 0; Medium = 1; Low = 2 }
$sorted  = $findings | Sort-Object { $rank[$_.Severity] }, Check, Object
$summary = $findings | Group-Object Check | Sort-Object Count -Descending |
    Select-Object @{ Name = 'Check'; Expression = { $_.Name } }, Count

$sorted | Export-Csv -Path $csvPath -NoTypeInformation

$style = '<style>body{font-family:Segoe UI,Arial,sans-serif;margin:24px} table{border-collapse:collapse;margin-bottom:24px} th,td{border:1px solid #ccc;padding:4px 8px;text-align:left;vertical-align:top} th{background:#eee}</style>'
$intro = "<h1>Zaraa Health access audit</h1><p>Run $(Get-Date -Format 'yyyy-MM-dd HH:mm') on $env:COMPUTERNAME. Stale threshold: $StaleDays days. Findings: $($findings.Count).</p>"
$body  = ($summary | ConvertTo-Html -Fragment -PreContent '<h2>Summary</h2>' | Out-String) +
         ($sorted  | ConvertTo-Html -Fragment -PreContent '<h2>Findings</h2>' | Out-String)
ConvertTo-Html -Title 'Zaraa Health access audit' -Head $style -Body ($intro + $body) | Out-File -FilePath $htmlPath -Encoding utf8

$summary | Format-Table -AutoSize
Write-Output "Findings: $($findings.Count)"
Write-Output "CSV:  $csvPath"
Write-Output "HTML: $htmlPath"