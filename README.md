# Zaraa Health, Inc: A Hybrid Identity Lab


Objective: I am automating joiner, mover and leaver (JML) user processing with auditing and access governance, across both on-premises Active Directory and Microsoft Entra ID.


The lab also walks through a problem facing many real-world organizations with legacy domain structures today: federating with AD FS, then migrating to cloud authentication.

## Lab environment
- I am using Hyper-V (Windows Server 2022) to create on-premises AD domain `zaraainc.local`, the source of authority for identities
- I am using a P2 trial license of Microsoft Entra ID tenant with custom domain `zaraainc.com`, connected through Entra Connect Sync
- I set up AD FS federation, but then later show how to retire it in favor of Password Hash Sync

#
Zaraa Health, Inc. is a fictional healthcare organization. All names and data are fictional.

| Phase | Topic | Status |
| --- | --- | --- |
| 0 | Directory Foundation | COMPLETE |
| 1 | Joiner, Mover, Leaver (JML) Automation | COMPLETE |
| 2 | On-Prem Access Governance and Audit Reports | COMPLETE |
| 3 | Hardening, GPO and gMSA | COMPLETE |
| 4 | Hybrid Identity with Entra Connect Sync | COMPLETE |
| 5 | Cloud Access Controls | COMPLETE |
| 6 | AD FS Federation and Migration to Cloud Authentication | COMPLETE |


# Phase 0: Directory Foundation

In this phase, I created the on-premises AD directory foundation for Zaraa Health, Inc. In my home lab, I used Hyper-V and Microsoft Windows Server 2022 to create an Active Directory domain. I used Server Manager to install AD DS and promote this VM ZARAAINC-DC1 to Domain Controller. I used this AD environment in my recent studying for the SC-300 certification, so here is some cleanup that I needed to script out!

![UPN Cleanup](docs/images/UPN-Cleanup.jpg)
First, I had UPN suffix zaraainc.onmicrosoft.com still set from my study lab environment. Because I am reusing this VM for this project, I need to identify users with the suffix, replace the UPN with my newly registered domain zaraainc.com and remove the old domain.

![Create OU](docs/images/whatif.jpg)

Next, I used `New-ZaraaOUStructure.ps1` to script out the new OU tree. The script uses if/elseif statements to account for OUs that already exist from the previous project. For each existing OU it writes "Exists" instead of trying to create it again, so it can be rerun without errors.

Here is the newly created Zaraa Health, Inc. on-premises Active Directory domain tree. Both screenshots were taken when the OU for domain local groups was still named `Resource`. The scripts now create and use `Domain Local`.

![Directory Tree](docs/images/ADUC1.jpg)

# Phase 1: Joiner, Mover, Leaver (JML) Automation
I created a fictional export of HR data `config/hr-feed.csv` as the source of truth for AD user accounts. `Script-ZaraaJML.ps1` matches each HR record to AD by EmployeeID and takes one action:

It creates new hires (joiners)

It updates roles and location changes (movers)

Or it disables terminated staff (leavers)

So accounts that already match the HR data in the feed file are left alone, the script is safe to run every day! Each run supports `-WhatIf`, and exports to a CSV log file. Additionally, leavers produce a log file that saves their groups before removal, so if the termination is reversed, access can be regranted. However, each of these reversed terminations is flagged for HR review before permissions are granted.

Following principles of least privilege, I used the **AGDLP** Access model. So, users are placed into security groups based on role (e.g. `Lab-Supervisors`), role security groups are nested in domain local security groups based on permissions (e.g. `LabShare-Modify`), and only these domain local groups are granted permissions, so no user is ever assigned access directly.

![JML Script](docs/images/JMLscript.jpg)

Automation: Joining, safely rerunning, Moving, and Leaving.

![Rejoiner](docs/images/rejoiner.jpg)

Rejoiners are flagged for HR review.

![Can it break?](docs/images/breaktesting.jpg)

Trying some breaktesting. Created a second James Carter, who was automatically assigned jcarter2 and james.carter2@zaraainc.com.
Leaving role blank generates an error message.

# Phase 2: On-Prem Access Governance and Audit Reports
This phase implements an audit script to run against AD, not Entra, because the things it checks live only in AD: the privileged groups, password flags, domain local security groups and the Disabled OU never sync to the cloud. In a production environment, this script could be scheduled to run periodically via scheduled task or gMSA.

What am I auditing? These checks were selected based on standard FISMA audit criteria.

| Check | What it flags | Severity | Rule it enforces |
| --- | --- | --- | --- |
| Elevated Privilege accounts |Any user in Domain Admins, Enterprise Admins, Schema Admins, Administrators, Account Operators, Backup Operators or Server Operators (including through nesting) whose account is outside Admin\Accounts | High | Admin rights only on separate EP accounts designated with adm- |
| AGDLP violation | A user placed directly in a domain local group | High | Users get access only through role groups |
| Password policy exception | Enabled accounts with password never expires or password not required | High (Medium in Service Accounts) | Every password expires, unless an exception is documented |
|Role drift | Users in a role group the role map doesn’t grant them, missing a group it does, or with no role-map entry | Medium / Low | Access matches the role map |
| Stale user | Enabled users with no logon in the last 90 days (or never, if created before that) | Medium | Unused accounts get disabled |
| Leaver hygiene | Disabled accounts still in groups or outside the Disabled OU | Medium / Low | The leaver process ran fully |
| Empty group | Groups under Groups with no members | Low | Every group has a purpose |
| Stale computer | Enabled workstations with no logon in 90 days | Low | Retired devices get disabled |

`Script-ZaraaAccessAudit.ps1` is a read-only audit script that checks Active Directory against the lab's own access rules and produces a CSV and HTML findings report.

First let's try running the script with 3 mock audit findings: I gave IT specialist rhayes domain admin privileges "temporarily", added pharmacy tech tnguyen directly into the LabShare-Modify security group (recall that I implemented these permission-based security groups with the intent that role-based security groups will populate them and no users directly), and echen somehow obtained a password that doesn't expire because "user kept forgetting to change it".

Here is the output of that audit:

![Access Audit](docs/images/Screenshot.jpeg)

These findings can be easily remediated of course:
>Remove-ADGroupMember -Identity 'Domain Admins'   -Members rhayes  -Confirm:$false
>
>Remove-ADGroupMember -Identity 'LabShare-Modify' -Members tnguyen -Confirm:$false
>
>Set-ADUser -Identity echen -PasswordNeverExpires $false

As you can see, the built-in Administrator account shows up several times in this audit. This Admin account will always show up here flagged for elevated privilege access. This account serves as a break-glass admin account, and, in addition to documenting this accepted risk, we can implement very complex password requirements, specify owners, sign-ins logged and reviewed, among other risk mitigation strategies.

# Phase 3: Hardening, GPO and gMSA 

I created a domain admin account that follows the naming conventions of my company. Since the built-in Admin account is emergency use only, I used ZARAAINC\adm-azaraa throughout the rest of this project.

I also implemented domain password and lockout policies based on DoD STIG-style standards: at least 14 characters, complexity on, expiry every 60 days, 24 passwords remembered, and lockout after 3 failures. 

**Why STIG values and not NIST 800-63B?** NIST SP 800-63B says verifiers shall not force periodic password changes or require character-type composition rules, because both push users toward predictable patterns like `Spring2026!`. Instead it asks for longer passwords (15 or more characters when the password is the only factor), checks against lists of breached or common passwords, and MFA. Because later in this project we are seeking solutions for legacy AD FS systems migrating into the cloud, this lab uses the STIG values. In production, we may want to move toward a NIST 800-63B model, and a good starting place is incorporating Microsoft Entra Password Protection's custom banned-password list, since on-premises AD does not provide this capability and fits naturally once the domain is hybrid in the next phase.

Next I configured two GPOs: an Audit Policy GPO linked to the Domain Controllers and Zaraa Health OUs, and a Workstation Security GPO linked to the Workstations OU.

**Enabled settings within the Audit Policy GPO**
| Category | Subcategory | Why |
| --- | --- | --- |
| Account Logon | Credential Validation | Bad passwords (4776) |
| Account Logon | Kerberos Authentication Service | Logons and failures (4768, 4771) |
| Account Management | User Account Management | Creates, resets, lockouts (4720, 4724, 4740) |
| Account Management | Security Group Management | Group membership changes (4728, 4732) |
| Logon/Logoff | Logon | Who logged on where (4624, 4625) |
| Logon/Logoff | Account Lockout | Lockout source (4625 with lockout status) |
| DS Access | Directory Service Changes | Before/after values on AD objects (5136) |
| Policy Change | Audit Policy Change | Someone turning auditing off (4719) |

**Enabled settings within the Workstation Security GPO**

- Interactive logon: Machine inactivity limit = 900 seconds
- Interactive logon: Message title with text = This system and its contents are CONFIDENTIAL and property of ZARAA HEALTH, INC.
- User Rights Assignment > Deny log on locally = ZARAAINC\Domain Admins and Enterprise Admins

Finally, creation of the gMSA account to automate running the audit script.

> Add-KdsRootKey -EffectiveTime ((Get-Date).AddHours(-10))
>
> $base = (Get-ADDomain).DistinguishedName
>
> New-ADGroup -Name 'gmsa-audit-Hosts' -GroupScope DomainLocal -GroupCategory Security `
>
>>   -Path "OU=Groups,OU=Admin,OU=Zaraa Health,$base" `
>>
>>   -Description 'Computers allowed to use gmsa-audit'
>
> Add-ADGroupMember 'gmsa-audit-Hosts' -Members (Get-ADComputer $env:COMPUTERNAME)
>
> New-ADServiceAccount -Name 'gmsa-audit' -DNSHostName 'gmsa-audit.zaraainc.local' `
>>
>>   -Path "OU=Service Accounts,OU=Zaraa Health,$base" `
>>
>>   -PrincipalsAllowedToRetrieveManagedPassword 'gmsa-audit-Hosts'
>
> Install-ADServiceAccount 'gmsa-audit'
>
> Test-ADServiceAccount 'gmsa-audit'   # True

I removed the 10 hour waiting period for the KDS root key, and originally I specified my DC in the list of authorized computers to use this account. In production, however, this would be a security group, so I went back and created group gmsa-audit-hosts and added ZARAAINC-DC1 into it.

I set up the audit script to run weekly. First by enabling *Log on as a batch job* in the GPO for `ZARAAINC\gmsa-audit$`, then configuring a new scheduled task to run every Monday. Using `-LogonType Password` with a gMSA tells Task Scheduler to fetch the password from AD itself. 

# Phase 4: Hybrid identity with Entra Connect Sync
This phase connects the on-premises domain to the Entra ID tenant. AD stays the source of authority. My aim for this phase is that the JML script from Phase 1 still automatically creates, moves and disables accounts, while Entra Connect Sync (only Connect Sync can set up AD FS) carries those changes to the cloud every 30 minutes. Users sign in to Microsoft 365 and Entra with their AD password through password hash sync (PHS).

First I verify the domain `zaraainc.com` within Entra ID.
![Verified!](docs/images/domainverify.jpg)

I need to fix the UPNs for our on-prem users using script `Set-ZaraaUpnSuffix.ps1`. During my SC-300 certification exam prep, I created a lot of users within the cloud, and I think I am going to leave them for now. After I sync, accounting for existing users before the domain was even verified is a great realistic exercise, and telling identities apart is a daily IAM task. Not to mention challenges with soft matching.

![UPNs look good](docs/images/upnsync.jpg)

On-prem users look ready for sync! As you can see, the adm-azaraa domain admin account stays `adm-azaraa@zaraainc.local` and that is on purpose. Admin accounts never sync to Entra.

There are still a few more things I need to do before I can sync to the cloud. I need to take an inventory of existing cloud users which I exported to `user-inventory-before-sync.csv`. For privacy, the published file leaves out the admin and guest accounts, and the remaining account names are replaced with placeholders.

![Inventory cloud users](docs/images/inventoryusers.jpg)

Time to begin syncing. I only synced the OUs Zaraa Health\Users, Groups, and Workstations. Additionally, I will enable password writeback for enabling SSPR later on.

![OU filtering](docs/images/oufiltering.jpg)

And it looks successful!

![Synced](docs/images/synced.png)

Now that we have synced these OUs, it is time to test the JML process end to end. If everything is configured correctly, when the JML script moves a leaver to Disabled\Users, the account leaves sync scope, and Entra deletes the cloud user on the next sync.


I edited the `config/hr-feed.csv` to notionally represent personnel action output feed by the HR team of Zaraa Health. In this case, I edit the csv to show hiring a new nurse (Martin Connor), a lab supervisor stepped down from their role to take a job working as a technologist (Maria Lopez), and a member of the organization quit (Emily Chen).

![Before JML](docs/images/beforesync.jpg)

As you can see, mconnor does not yet exist, mlopez is still in the supervisor group, and echen is still a member of her groups. Now that the HR feed has been edited, I ran the JML script from Phase 1 `Script-ZaraaJML.ps1`

![After JML](docs/images/aftersync.jpg)

After running the JML script and resyncing to the cloud, we can see that within Entra ID: Maria Lopez is no longer a member of the Lab-Supervisors group, Martin Connor exists and is in the Nursing-RNs group, and Emily Chen no longer exists. In the last line, you can see that her AD account has been moved to disabled users.

# Phase 5: Cloud Access Controls

Using Conditional Access within Entra, I have created access controls that require MFA for all admin roles, block legacy clients, require MFA for risky sign-ins, and force compromised users to reset their passwords.

![CA logins](docs/images/calogin.jpg)

Here Maria and the owner account both log in before and after the CA policies were turned on.

![Risky](docs/images/risky.jpg)

![Risky2](docs/images/maria.jpg)

Then I tried logging in as Maria after marking her account compromised. The CA policy caught the compromised user, and forced a password change. For a synced user, remediation means a secure password change, which only works because SSPR writeback sends the new password to AD, which we enabled within Connect Sync in the previous section of this project. Without writeback, a risky hybrid user would be stuck.

What about Privileged Identity Management (PIM)?

I made my cloud admin account eligible for the Hybrid Identity Administrator role, and confirmed I could approve the request from my owner account. 

![PIM](docs/images/pim.jpg)

From here, in a production environment, I would script out exporting logs for sign-in, audit, PIM resource audits, provisioning, and anything else for auditing via a Microsoft Graph PowerShell script.

# Phase 6: AD FS Federation and Migration to Cloud Authentication 

## Federating zaraainc.com

This phase runs a migration that many large organizations are currently going through. I federated `zaraainc.com` with AD FS on a new VM called ADFS01, so that Entra sends sign-ins for that domain back on-premises. Then I moved off AD FS the way Microsoft recommends: test cloud authentication on a pilot group with staged rollout, cut the whole domain over to password hash sync (PHS), and finally decommission AD FS.

1. First I need to add a zone for `sts.zaraainc.com` on the DC.
`sts.zaraainc.com` is the federation service name that I am using, and the address that users will get redirected to when they sign in. STS is *Security Token Service*, the role that AD FS plays: it checks the AD password and gives the user a signed token that Entra trusts in place of checking the password itself.
>Add-DnsServerPrimaryZone -Name 'sts.zaraainc.com' -ReplicationScope Forest
>
>Add-DnsServerResourceRecordA -ZoneName 'sts.zaraainc.com' -Name '@' -IPv4Address '10.10.10.30'
>
>Resolve-DnsName sts.zaraainc.com

2. Creating a TLS certificate
Because I am not standing up a trusted certificate authority for the purpose of this lab, I used the self-signed certificate `.cer` file I created on SYNC01.

![Certificate creation](docs/images/cer.jpg)

After that it was just a matter of publishing it to AD as a trusted root cert

>certutil -dspublish -f C:\Certs\sts.zaraainc.com.cer RootCA

And then importing it into Trusted Root CA on SYNC01 and ADFS01.

3. Federate!

![Managed](docs/images/managed.jpg)

The process is fairly straightforward. I ran Entra Connect Sync on SYNC01 again, and configured the ADFS Farm using the wizard.

![Federated!](docs/images/federated.jpg)

We've come so far and done so much for this moment. Finally, `zaraainc.com` is federated. But don't take my word for it, let's prove `zaraainc.com` is federated.

![Forward](docs/images/forward.jpg)

If I attempt to log into `myapps.microsoft.com` outside of the VM environment as `martin.connor@zaraainc.com`, then the browser now forwards my address to `sts.zaraainc.com`, which it cannot find. Inside the VM, symbolizing the organization's private network, Martin's account logs right into the cloud and enterprise applications without issue.

## Migrating off federation

Before we can cut over, let's test cloud authentication with a staged rollout. Then, I'll cut over the domain and decommission AD FS.

1. Create a pilot test group

I created a cloud security group in Entra called `CloudAuth` and placed Sarah Miller inside of it. Then from Entra > Connect Sync, I turned on Password Hash Sync and included that group in the Managed Groups for it.

![PHS](docs/images/staged.jpg)

Now when I attempt to log into `myapps.microsoft.com` as Sarah Miller outside of the VM environment, sign-in succeeds because her PHS hash is checked instead of being redirected to `sts.zaraainc.com`. In the sign-in logs, Sarah's sign-in no longer shows AD FS as the token issuer, but for mconnor it does.

This point might initially seem like a successful end to the project. After all, now pilot users can sign in from inside and outside the private network. Also, CA policies still apply to those users. But SSPR writeback doesn't work through Connect Sync for staged users, so admins have to reset their passwords. And if a pilot user leaves the organization, they need to be manually switched back to AD FS. The whole point of the pilot is to cut over the entire domain and end AD FS.

In a real organization, you'd grow the pilot in waves until the success criteria hold true. Then you'd cut over everyone else all at once.

2.  Cut over 

Back on SYNC01, I ran the wizard again and selected Password Hash Synchronization. 

![Managed again](docs/images/mana.jpg)

Martin Connor can log back into the cloud outside of the private network, with no redirect to `sts.zaraainc.com`.

![Martin](docs/images/martin.jpg)

I deleted the `CloudAuth` security group, and turned Staged Rollout Off in Entra > Connect Sync. On DC1, I deleted the gMSA account that was automatically created during ADFS, removed ADFS01 from the domain, removed the certificate from my servers, and shut down and deleted the ADFS01 VM.

`zaraainc.com` has officially migrated off federation.

#

## Closing

This lab follows an identity through its full lifecycle: from an HR record to an Active Directory account to a protected sign-in in Entra ID. 

Building it meant working through the same tradeoffs a production team faces: least privilege against convenience, automation against control, and federation against simpler cloud authentication. Some of the best lessons came from things I broke, like a password policy blocking a risk-based reset until I traced it back to the minimum password age. 

Thank you for reading. I learned a lot building this, and I would love to hear how you would have approached it. Feedback and questions are welcome.