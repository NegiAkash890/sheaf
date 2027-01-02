# The AI Sheaf uses

Nothing has to be downloaded. Sheaf comes with a reader of its own, 33 MB inside the app. It has two parts: a table that says, for each of 60,000 words, what it is about, and a small language model that reads whole sentences. Together they find what belongs together, and find a file when you ask in other words than the file uses. Everything runs on your computer, and nothing is sent anywhere.

The table was made by letting EmbeddingGemma 2, an open model by Google, read words and their meanings from the WordNet dictionary, then writing down what it made of them. The small model is [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2), an open model under the Apache 2.0 licence. Both know English best. Words it has never seen, such as names, still tie files together when they share them.

## A bigger search model

EmbeddingGemma 2 itself is one click away in **Settings**. It is about 0.5 GB, and it understands more ways of saying the same thing, and more languages. Reading a thousand files takes minutes instead of seconds. When you change from one to the other, Sheaf works from the text it has already read, so no file is opened again. If you used Sheaf before it had its own reader, you have this model already and nothing changes.

## Who writes the names

Sheaf names your books by itself: after the kind of paper in them, a common name that fits ("Recipes", "Home Loan"), or the words your files share. For better names, choose who writes them:

| Writer | Download | What you get |
|---|---|---|
| Apple Intelligence | nothing more | Comes with macOS 26, where it is turned on. Sheaf uses only the model on your Mac. |
| Granite | 2.1 GB, once | An open model for any Mac with Apple silicon. |
| Granite Light | 1.25 GB, once | Smaller and quicker, with simpler names. |

You can switch in Settings at any time. Which files belong together never depends on this choice. Sheaf does not ship these writers; setup downloads them and you accept their licences.

## Finding photos by what they show

Type "a dog on the beach" and the photo comes up, whatever its name. This needs a larger version of the search model that can also see: 671 MB, in **Settings**. It then reads your documents too, in place of Sheaf's own reader.

- Photos are looked at in the background after your documents, about one a second on an M2 Mac. It can stop and carry on at any time.
- It reads text exactly as the plain search model does, so your documents are not read again and the plain model can be removed afterwards.
- Screenshots are looked at too, so "a map with a blue route" can find one. Their text is still the surest way to find them.
- Photos are also sorted into collections by what they show, from a fixed list of 33 subjects such as birds, food, mountains and sports. No other model is needed for this. A photo that fits none of them stays on its own.
- Without it, photos are still found by the text in them and by Apple's picture labels.

## On Windows

- Sheaf's own reader is the same, and finds the same things.
- Words in pictures and scans are read by Windows itself. What a photo shows is told by a small model in the app, MobileNet V2 by Google, 3.6 MB, under the Apache 2.0 licence.
- Names can come from Granite or Granite Light, or from the model that Microsoft Edge offers on some PCs.
- The bigger search model and finding photos by describing them are on the Mac only for now.

## Memory on smaller Macs

- Sheaf's own reader needs almost nothing. What follows is about the AI you can add.
- The models are released from memory a few minutes after last use.
- The models are small enough to be loaded together (about 2.5 GB with Granite Light, 3 GB with Granite).

After the first time only new or changed files are read again.
