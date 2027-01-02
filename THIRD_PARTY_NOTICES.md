# Third-party notices

Sheaf itself is licensed under the Apache License 2.0.

## Bundled in the application

| Component | Licence | Use |
|---|---|---|
| The table of words Sheaf reads with (`Resources/Reader/words.bin`) | Apache 2.0, with the WordNet licence below | What each word is about. Made for Sheaf from what EmbeddingGemma 2 (Google, Apache 2.0) says of words, of dictionary entries from WordNet 3.0, of descriptions of open-source Python packages and of made-up papers. No model weights are in it |
| [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2) (`Resources/Reader/model.bin`) | Apache 2.0 | The small language model that reads along with the table. By the Sentence Transformers project, from MiniLM by Microsoft (MIT). Changed for Sheaf: stored with 8 bits a number, and a matrix added that puts what it says in the same numbers as the table |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.x | MIT (with bundled components under their own permissive licences, see Sparkle's LICENSE) | Optional software updates |

Sparkle: Copyright (c) 2006-2013 Andy Matuschak, 2011-2014 Kornel Lesiński, 2015-2017 Mayur Pawashe, 2014 C.W. Betts, 2014 Petroules Corporation, 2014 Big Nerd Ranch, and other Sparkle contributors. Permission is granted under the MIT licence; the full text ships inside `Sparkle.framework`.

Sheaf also links system frameworks provided by macOS (SwiftUI, AppKit, PDFKit, Vision, NaturalLanguage, Accelerate, SQLite).

### WordNet

```
WordNet Release 3.0

This software and database is being provided to you, the LICENSEE, by
Princeton University under the following license.  By obtaining, using
and/or copying this software and database, you agree that you have
read, understood, and will comply with these terms and conditions.:

Permission to use, copy, modify and distribute this software and
database and its documentation for any purpose and without fee or
royalty is hereby granted, provided that you agree to comply with
the following copyright notice and statements, including the disclaimer,
and that the same appear on ALL copies of the software, database and
documentation, including modifications that you make for internal
use or for distribution.

WordNet 3.0 Copyright 2006 by Princeton University.  All rights reserved.

THIS SOFTWARE AND DATABASE IS PROVIDED "AS IS" AND PRINCETON
UNIVERSITY MAKES NO REPRESENTATIONS OR WARRANTIES, EXPRESS OR
IMPLIED.  BY WAY OF EXAMPLE, BUT NOT LIMITATION, PRINCETON
UNIVERSITY MAKES NO REPRESENTATIONS OR WARRANTIES OF MERCHANT-
ABILITY OR FITNESS FOR ANY PARTICULAR PURPOSE OR THAT THE USE
OF THE LICENSED SOFTWARE, DATABASE OR DOCUMENTATION WILL NOT
INFRINGE ANY THIRD PARTY PATENTS, COPYRIGHTS, TRADEMARKS OR
OTHER RIGHTS.

The name of Princeton University or Princeton may not be used in
advertising or publicity pertaining to distribution of the software
and/or database.  Title to copyright in this software, database and
any associated documentation shall at all times remain with
Princeton University and LICENSEE agrees to preserve same.
```

## In the Windows version only

| Component | Licence | What it does |
|---|---|---|
| [SQLite](https://sqlite.org) (`Sources/CSQLite`) | Public domain | The library file. On a Mac, macOS brings its own |
| [PDFium](https://pdfium.googlesource.com/pdfium/) (a library beside the program, not in this repository) | BSD 3-Clause and Apache 2.0 | Reads PDFs |
| [GeoNames](https://www.geonames.org), through [all-the-cities](https://github.com/zeke/all-the-cities) (`Resources/Reader/known.txt`) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | Names of cities and towns. Changed for Sheaf: only the larger places, names only |
| [Faker](https://github.com/joke2k/faker) (`Resources/Reader/known.txt`) | MIT | First and last names. Changed for Sheaf: many countries put together |
| [Tauri](https://github.com/tauri-apps/tauri), its plugins, and [rfd](https://github.com/PolyMeilex/rfd) (`windows/shell`) | MIT or Apache 2.0 | The window. All crates in it, with their licences: `windows/licences.txt` |
| [MobileNet V2](https://github.com/google-coral/test_data) (`Resources/Reader/sees.bin`) | Apache 2.0 | The small model that says what a photo shows. By Google. Changed for Sheaf: its weights are as they were, in a file of Sheaf's own, with plain words for what it knows |
| [Swift](https://www.swift.org) and its Foundation, with ICU inside (libraries beside the program) | Apache 2.0 with Runtime Library Exception; ICU: Unicode License v3 | What the core is written in |
| Microsoft Visual C++ Runtime (`vcruntime140.dll`, `msvcp140.dll` and their kin) | Microsoft's terms for redistributable code | Needed by every program built with Microsoft's tools |
| [Inter](https://github.com/rsms/inter) (`windows/ui/fonts`) | SIL Open Font License 1.1 | The letters |

Faker: Copyright (c) 2012 Daniele Faraglia. The word list also uses WordNet, whose licence is above.

## Not bundled: used at runtime if you install them

Sheaf does not include or redistribute these models or the model runner. You install them yourself and their licences apply to your use of them.

| Component | Licence | Notes |
|---|---|---|
| [Ollama](https://github.com/ollama/ollama) | MIT | Local model runner |
| EmbeddingGemma 2 (Google), text and text-with-vision versions | Apache 2.0 | Bigger search model, if you choose it. The version with vision is optional and finds photos by what they show |
| `nomic-embed-text` (Nomic AI) | Apache 2.0 | Embedding model option |
| `phi3.5` (Microsoft Phi-3.5-mini-instruct) | MIT | Reasoning model option with a standard open-source licence |
| `llama3.2:3b` (Meta) | Llama 3.2 Community License | Reasoning model option. This is a custom licence with an Acceptable Use Policy, not an OSI-approved open-source licence. Read it before use: https://www.llama.com/llama3_2/license/ |

Licences were checked against the publishers' model cards in November 2026. If you redistribute a build that bundles any model, you take on that model's redistribution terms.

## Lucide icons

The interface icons are from Lucide (https://lucide.dev), used under the ISC licence.
Copyright (c) Lucide Icons and Contributors.

Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies.
