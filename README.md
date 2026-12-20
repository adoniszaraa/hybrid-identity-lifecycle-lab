# Zaraa Health, Inc: A Hybrid Identity Lab

Objective: I am automating joiner, mover and leaver processing with audit-ready access governance, built across both on-premises Active Directory and Microsoft Entra ID. 

The lab also walks through a real-world modernization path facing many legacy domain structures today: federating with AD FS, then migrating to cloud authentication with a staged rollout.

## Lab environment
- I am using Hyper-V (Windows Server 2022) to create on-premises AD domain `zaraainc.local`, the source of authority for identities
- I am using a P2 trial license of Microsoft Entra ID tenant with custom domain `zaraainc.com`, connected through Entra Connect Sync
- I will set up AD FS federation, but then later show how to retire it in favor of Password Hash Sync

#
Zaraa Health, Inc. is a fictional healthcare organization. All names and data are fictional.

| Phase | Topic | Status |
| --- | --- | --- |
| 0 | Directory foundation | COMPLETE |
| 1 | Joiner, Mover, Leaver (JML) Automation | COMPLETE |
| 2 | Access governance and audit reports | Planned |
| 3 | Security baseline, GPO and delegation | Planned |
| 4 | Hybrid identity with Entra Connect Sync | Planned |
| 5 | Cloud access controls (Entra ID P2) | Planned |
| 6 | AD FS federation and migration to cloud authentication | Planned |
| 7 | Troubleshooting and client monitoring | Planned |

# Phase 0: Directory Foundation

In this phase, I created the on-premises AD directory foundation for Zaraa Health, Inc. In my home lab, I used Hyper-V and Microsoft Windows Server 2022 to create an Active Directory domain. I used Server Manager to install AD DS and promote this VM ZARAA-DC1 to Domain Controller. I used this AD environment in my recent studying for the SC-300 certification, so here is some cleanup that I needed to script out!

![UPN Cleanup](docs/images/UPN-Cleanup.jpg)
First, I had UPN suffix zaraainc.onmicrosoft.com still set from my study lab environment. Because I am reusing this VM for this project, I need to identify users with the suffix, replace the UPN with my newly registered domain zaraainc.com and remove the old domain.

![Create OU](docs/images/whatif.jpg)

Next, I used New-ZaraaOUStructure.ps1 to script out the new OU tree. Included if/elseif statements within the script to account for existing OU's from the previous project. For these existing OU's, write-output "Exists" for all existing OU if the script is ran to ensure no errors occur.

Here is the newly created Zaraa Health, Inc. on-premises Active Directory domain tree.
![Directory Tree](docs/images/ADUC1.jpg)

# Phase 1: Joiner, Mover, Leaver (JML) Automation
I created a fictional export of HR data `config/hr-feed-.csv` as the source of truth for AD user accounts. `Script-ZaraaJML.ps1` matches each HR record to AD by EmployeeID and takes one action:

It creates new hires (joiners)

It updates roles and location changes (movers)

Or it disables terminated staff (leavers)

So accounts that already match the HR data in the feed file are left alone, the script is safe to run everyday! Each run supports `-WhatIf`, and exports to a CSV log file. Additionally, leavers produce a logfile that saves their groups before removal, so if the termination is reversed, access can be regranted. However, each of these reversed terminations is flagged for HR review before permissions are granted.

Following principles of least privilege, I used the **AGDLP** Access model. So, users are placed into security groups based on role (e.g. `Lab-Supervisors`), role security groups are nested in domain local security groups based on permissions (e.g. `LabShare-Modify`), and only these domain local groups are granted permissions, so no user is ever assigned access directly.

![JML Script](docs/images/JMLscript.jpg)

Automation: Joining, safely rerunning, Moving, and Leaving.

![Rejoiner](docs/images/rejoiner.jpg)

Rejoiners are flagged for HR review.

![Can it break?](docs/images/breaktesting.jpg)

Trying some breaktesting. Created a second James Carter, who was automatically assigned jcarter2 and james.carter2@zaraainc.com.
Leaving role blank generates an error message.