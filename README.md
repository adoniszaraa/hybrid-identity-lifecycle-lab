# Hybrid Identity Lifecycle Lab
Synopsis: Joiner, Mover, Leaver automation with audit-ready access governance across on-premises Active Directory and Microsoft Entra ID
#
Zaraa Health, Inc. is a fictional healthcare organization. All names and data are fictional.

| Phase | Topic | Status |
| --- | --- | --- |
| 0 | Directory foundation | COMPLETE |
| 1 | Joiner, mover, leaver automation | Planned |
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