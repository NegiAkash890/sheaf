# Privacy policy

Sheaf is built so that there is nothing to collect.

- **Your files stay on your Mac.** Reading, embedding, summarising, searching and organising all happen locally. File contents, names and metadata are never sent anywhere.
- **No cloud models.** Ollama can list models that run on its servers. Sheaf leaves them out and refuses to send them anything.
- **Photos too.** If you turn on searching photos by what is in them, the model that looks at them runs on your Mac. No photo leaves it.
- **Network use.** Sheaf needs none. If you add a bigger AI, it connects to the model server on your own machine (`127.0.0.1:11434`), with one exception that you start yourself: if Ollama is not on your Mac yet, Sheaf downloads it once from its official release page on GitHub (`github.com/ollama/ollama`), checks it against the checksum published there, and keeps it in its own folder. Nothing about you or your files is part of that request. When you choose to download a model, Sheaf asks that local server (Ollama) to fetch it, and Ollama downloads it from its own model library; nothing about your files is part of that request. If a release has in-app updates enabled and you choose to check for updates, it fetches the update feed from the project's release hosting; no identifying information is added.
- **The app has no telemetry, analytics, crash reporting, accounts, advertising or tracking.** There is no server operated by the Sheaf project.
- **What is stored.** A SQLite database in `~/Library/Application Support/Sheaf` holds file paths, extracted text passages, summaries, vectors (for photos too, if you turn that on), relationships, plans and the change journal. When a file is gone from your folders, what Sheaf read from it is erased after 30 days; only its name, its old place and its collection are kept, in case it comes back. Delete that folder to remove it all.
- **The website** is static and has no sign-up. Only if you press **Yes** on the banner, it counts visits and clicks on the download button with Google Analytics, which sets cookies. Press **No thanks** and nothing is loaded or stored. Advertising features and personalised ads are switched off. This applies to the website only, never to the app.

Ollama and the models you install are separate software with their own policies.
