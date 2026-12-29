# Third-party notices

Sheaf itself is licensed under the Apache License 2.0.

## Bundled in the application

| Component | Licence | Use |
|---|---|---|
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.x | MIT (with bundled components under their own permissive licences, see Sparkle's LICENSE) | Optional software updates |

Sparkle: Copyright (c) 2006-2013 Andy Matuschak, 2011-2014 Kornel Lesiński, 2015-2017 Mayur Pawashe, 2014 C.W. Betts, 2014 Petroules Corporation, 2014 Big Nerd Ranch, and other Sparkle contributors. Permission is granted under the MIT licence; the full text ships inside `Sparkle.framework`.

Sheaf also links system frameworks provided by macOS (SwiftUI, AppKit, PDFKit, Vision, NaturalLanguage, Accelerate, SQLite).

## Not bundled: used at runtime if you install them

Sheaf does not include or redistribute any model weights or the model runner. You install these yourself and their licences apply to your use of them.

| Component | Licence | Notes |
|---|---|---|
| [Ollama](https://github.com/ollama/ollama) | MIT | Local model runner |
| EmbeddingGemma 2 (Google), text and text-with-vision versions | Apache 2.0 | Default search model. The version with vision is optional and finds photos by what they show |
| `nomic-embed-text` (Nomic AI) | Apache 2.0 | Embedding model option |
| `phi3.5` (Microsoft Phi-3.5-mini-instruct) | MIT | Reasoning model option with a standard open-source licence |
| `llama3.2:3b` (Meta) | Llama 3.2 Community License | Reasoning model option. This is a custom licence with an Acceptable Use Policy, not an OSI-approved open-source licence. Read it before use: https://www.llama.com/llama3_2/license/ |

Licences were checked against the publishers' model cards in November 2026. If you redistribute a build that bundles any model, you take on that model's redistribution terms.

## Lucide icons

The interface icons are from Lucide (https://lucide.dev), used under the ISC licence.
Copyright (c) Lucide Icons and Contributors.

Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies.
