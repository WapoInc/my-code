# Azure Networking Test Scenarios

Hi, MEA CSA and SE teams!

Here are the Azure scripts I created for testing Azure networking scenarios. Feel free to download and run the student script. Check the scenario tabs in the instructor Draw.io diagram for tips and guidance on resolving the issues.

The [instructor deployment script](Instructor/deploy-instructor.sh) runs `az login --use-device-code` each time, leaving MFA and subscription selection to Azure CLI, then prompts for the Azure region and resource group. Subscription prompts depend on your Azure CLI version and login configuration. Press Enter at the region and resource group prompts to accept the displayed defaults; `AZURE_LOCATION` and `AZURE_RESOURCE_GROUP` override those defaults.

If you would like a one-on-one session or a session with a small, focused group, please contact me and we can arrange one.

Happy hacking!!!
guys, enjoy it !!! ..... xxxx
