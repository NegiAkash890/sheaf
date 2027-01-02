# Verifying the privacy claims

Sheaf says that your files never leave your Mac and that it needs no network at all. Only if you add a bigger AI does it talk to a model server, on your own machine, after a one-time download that you choose. You do not have to take that on trust. Here are four ways to check.

## 1. Look at Sheaf's network connections
Open Sheaf and start it reading a folder. In Terminal run:

```
lsof -nP -i | grep -i sheaf
```
You should see nothing, or connections only to `127.0.0.1` (port `11434`, the Ollama server on your Mac) if you added a bigger AI. Any other address would be a problem; if you see one, please open an issue. The one expected exception is `github.com`, only while Sheaf gets Ollama because you chose a bigger AI.

## 2. Block everything but your own machine
Use a firewall such as [LuLu](https://objective-see.org/products/lulu.html) (free) or Little Snitch. Deny Sheaf all connections except to `127.0.0.1`. Sheaf should keep working normally.

## 3. Go offline
Turn Wi-Fi off before you open Sheaf for the first time. Reading, search and organising should all work.

## On Windows
Open **Resource Monitor**, choose **Network**, and tick `sheaf.exe` and `sheaf-cli.exe`. You should see nothing, or only `127.0.0.1` if you added an AI. The window itself is drawn by `msedgewebview2.exe`, a part of Windows that may contact Microsoft for its own updates; the pages Sheaf shows in it are not allowed to reach any address. Going offline is the plainest check here too.

## 4. Read the code
The source is public. Only `Sources/SheafCore/AI/OllamaClient.swift` and `Sources/SheafApp/Setup/OllamaInstaller.swift` use networking APIs, and every URL in the code is on an allow-list. On Windows it is `windows/shell/src/ollama.rs`, which gets Ollama when you choose an AI. Run `./scripts/check-local-only.sh` to check this yourself. CI runs the same script on every change, so a pull request that adds a new network destination fails.

## What is not covered
- Ollama and the models are separate software with their own behaviour and policies. Ollama contacts its own library when you download a model.
- Downloading Ollama, a model or a Sheaf release needs a connection by nature.
- Choosing a bigger AI downloads Ollama (about 185 MB) from `github.com/ollama/ollama` once, if it is not on your Mac. Sheaf checks it against the SHA-256 checksum published with the release, which catches a damaged download, and checks that it is signed with Ollama's Apple developer ID (team `3MU9H2V9Y9`), which shows it really is from Ollama. If you would rather not use it, install Ollama yourself (ollama.com or `brew install ollama`) and Sheaf will use that.
- If a release enables in-app updates and you choose to check for updates, Sheaf fetches the update feed from the project's release hosting. No identifying information is added.

See the [privacy policy](../PRIVACY.md).
