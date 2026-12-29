# The AI Sheaf uses

Sheaf runs small AI models on your Mac, through a free model runner that setup installs for you. Nothing is sent anywhere.

One model of about 0.5 GB reads your files and finds what belongs together. It is all you need for your first collections, and their names come from words in your files. For better names, choose who writes them:

| Writer | Download | What you get |
|---|---|---|
| Apple Intelligence | nothing more | Comes with macOS 26, where it is turned on. Sheaf uses only the model on your Mac. |
| Granite | 2.1 GB, once | An open model for any Mac with Apple silicon. |
| Granite Light | 1.25 GB, once | Smaller and quicker, with simpler names. |

You can switch in Settings at any time. Which files belong together never depends on this choice. Sheaf does not ship the models; setup downloads them and you accept their licences.

## Finding photos by what they show

Type "a dog on the beach" and the photo comes up, whatever its name. This needs a larger version of the search model that can also see: 671 MB, or about 0.4 GB more than the plain one if you choose it during setup. It is ticked during setup when the folder you pick has pictures, and you can untick it. If you already use Sheaf, get it in **Settings**.

- Photos are looked at in the background after your documents, about one a second on an M2 Mac. It can stop and carry on at any time.
- It reads text exactly as the plain search model does, so your documents are not read again and the plain model can be removed afterwards.
- Screenshots are looked at too, so "a map with a blue route" can find one. Their text is still the surest way to find them.
- Photos are also sorted into collections by what they show, from a fixed list of 33 subjects such as birds, food, mountains and sports. No other model is needed for this. A photo that fits none of them stays on its own.
- Without it, photos are still found by the text in them and by Apple's picture labels.

## Memory on smaller Macs

- One file is processed at a time; nothing is batched across files.
- The models are released from memory a few minutes after last use.
- The models are small enough to be loaded together (about 2.5 GB with Granite Light, 3 GB with Granite).

Measured on an Apple Silicon Mac: 6 to 22 seconds per short text document for first-time understanding. After that only new or changed files are read again.
