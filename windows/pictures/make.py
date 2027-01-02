#!/usr/bin/env python3
"""Makes Resources/Reader/sees.bin, what Sheaf for Windows sees with: MobileNet V2 (Google, Apache 2.0), 8 bits a number, as
mobilenet_v2_1.0_224_quant.tflite from github.com/google-coral/test_data, with its weights unchanged, and the plain words for what it knows.
Needs: pip install tflite numpy. Usage: python3 make.py <mobilenet_v2_1.0_224_quant.tflite> <imagenet_labels.txt> <sees.bin>"""
import struct, sys
import numpy as np, tflite

# What is said of a picture: a wide word, a closer one, and which of the model's thousand things count towards it. Only things that
# look like themselves are here; what the model often takes for something else (clothes, tools, rooms) is left out, and nothing is said then.
# Where a word ends in ~ its closest thing is not named: the model knows three flowers, and takes every other one for a daisy.
WORDS = {
    "animal, bird": "cock|hen|ostrich|brambling|goldfinch|house finch|junco|indigo bunting|robin|bulbul|jay|magpie|chickadee|water ouzel|kite|bald eagle|vulture|great grey owl|black grouse|ptarmigan|ruffed grouse|prairie chicken|peacock|quail|partridge|African grey|macaw|sulphur-crested cockatoo|lorikeet|coucal|bee eater|hornbill|hummingbird|jacamar|toucan|drake|red-breasted merganser|goose|black swan|white stork|black stork|spoonbill|flamingo|little blue heron|American egret|bittern|crane|limpkin|European gallinule|American coot|bustard|ruddy turnstone|red-backed sandpiper|redshank|dowitcher|oystercatcher|pelican|king penguin|albatross",
    "animal, dog": "@Chihuahua..African hunting dog",
    "animal, cat": "@tabby..Egyptian cat",
    "animal, wild cat": "@cougar..cheetah",
    "animal, horse": "sorrel|zebra",
    "animal, farm animal": "hog|ox|ram|water buffalo",
    "animal, bear": "@brown bear..sloth bear|giant panda|lesser panda",
    "animal, monkey": "@orangutan..indri",
    "animal, elephant": "Indian elephant|African elephant|tusker",
    "animal, rabbit": "wood rabbit|hare|Angora",
    "animal, fish": "@tench..stingray|@barracouta..puffer",
    "animal, reptile": "@loggerhead..box turtle|@banded gecko..African crocodile|@thunder snake..sidewinder",
    "animal, insect": "@tiger beetle..lacewing",
    "animal, butterfly": "@admiral..lycaenid",
    "animal, spider": "@black and gold garden spider..wolf spider",
    "animal, sea animal": "jellyfish|sea anemone|brain coral|starfish|sea urchin|grey whale|killer whale|dugong|sea lion|hammerhead",
    "plant, flower~": "daisy|yellow lady's slipper|rapeseed",
    "plant": "pot",
    "nature, beach": "seashore|sandbar|breakwater",
    "nature, lake": "lakeside",
    "nature, mountain": "alp|volcano|valley|cliff|promontory",
    "nature, sea": "coral reef",
    "food, fruit": "Granny Smith|strawberry|orange|lemon|fig|pineapple|banana|jackfruit|custard apple|pomegranate",
    "food, vegetables": "broccoli|cauliflower|zucchini|spaghetti squash|acorn squash|butternut squash|cucumber|artichoke|bell pepper|cardoon|mushroom|head cabbage|corn",
    "food, meal": "pizza|cheeseburger|hotdog|guacamole|burrito|carbonara|meat loaf|consomme|hot pot|potpie|mashed potato|plate",
    "food, dessert": "trifle|ice cream|ice lolly|chocolate sauce",
    "food, bread": "pretzel|bagel|French loaf|dough",
    "drink, coffee": "espresso",
    "drink, wine": "red wine|wine bottle",
    "vehicle, car": "sports car|convertible|cab|minivan|beach wagon|jeep|limousine|racer|pickup|Model T|police van|ambulance",
    "vehicle, motorbike": "motor scooter|moped",
    "vehicle, bicycle": "mountain bike|bicycle-built-for-two",
    "vehicle, aeroplane": "airliner|warplane|wing",
    "vehicle, boat": "canoe|catamaran|trimaran|schooner|speedboat|gondola|lifeboat|container ship|liner|yawl|fireboat|pirate",
    "vehicle, train": "bullet train|electric locomotive|steam locomotive|freight car|passenger car|streetcar",
    "vehicle, bus": "school bus|trolleybus|minibus",
    "vehicle, lorry": "trailer truck|garbage truck|fire engine|tow truck|moving van",
    "sport, ball": "basketball|rugby ball|soccer ball|tennis ball|volleyball|golf ball|baseball|croquet ball|ping-pong ball",
    "sport, skiing": "ski",
    "building": "castle|palace|monastery|church|mosque|stupa|dome|bell cote|triumphal arch|obelisk|barn|beacon",
    "building, bridge": "suspension bridge|steel arch bridge|viaduct",
    "music, instrument": "acoustic guitar|electric guitar|grand piano|upright|violin|cello|drum|sax|flute|accordion|harp|banjo|trombone|cornet|French horn",
    "furniture": "studio couch|rocking chair|dining table|four-poster|crib|wardrobe|bookcase|folding chair",
    "electronics, computer": "laptop|notebook|desktop computer",
    "electronics, phone": "cellular telephone|dial telephone|pay-phone",
    "toy": "teddy|jigsaw puzzle",
}
model, labels, out = sys.argv[1:4]
names = [l.strip() for l in open(labels)]
names = [(n.split(None, 1)[1] if n.split(None, 1)[0].isdigit() else n).split(",")[0].strip() for n in names]
count = {n: names.count(n) for n in names}
word, of = list(WORDS), np.zeros(len(names), np.uint8)
for i, (w, things) in enumerate(WORDS.items()):
    for t in things.split("|"):
        if t.startswith("@"): a, b = (names.index(x) for x in t[1:].split("..")); rows = range(a, b + 1)
        else:
            rows = [k for k, n in enumerate(names) if n == t]
            if t == "crane": rows = rows[:1]          # the bird comes before the machine
            assert rows, t
        for r in rows: of[r] = i + 1
m = tflite.Model.GetRootAsModel(open(model, "rb").read(), 0); g = m.Subgraphs(0)
code = {v: k for k, v in vars(tflite.BuiltinOperator).items() if isinstance(v, int)}
def scale(i): q = g.Tensors(i).Quantization(); return float(q.ScaleAsNumpy()[0]), int(q.ZeroPointAsNumpy()[0])
def raw(i, kind): t = g.Tensors(i); return np.frombuffer(m.Buffers(t.Buffer()).DataAsNumpy().tobytes(), kind).reshape(t.ShapeAsNumpy())
ops = [(code[max(m.OperatorCodes(g.Operators(k).OpcodeIndex()).BuiltinCode(), m.OperatorCodes(g.Operators(k).OpcodeIndex()).DeprecatedBuiltinCode())], g.Operators(k)) for k in range(g.OperatorsLength())]
made, body, n = {}, b"", 0
adds = {}                                            # which result is added again later
for k, (name, o) in enumerate(ops):
    if name == "ADD":
        a = [made[x] for x in o.InputsAsNumpy()]; adds[k] = min(a)
    made[o.OutputsAsNumpy()[0]] = k
for k, (name, o) in enumerate(ops):
    if name in ("RESHAPE", "SOFTMAX"): continue
    i, r = o.InputsAsNumpy(), o.OutputsAsNumpy()[0]; s, z = scale(r); lo, hi = (0 - z) * s, (255 - z) * s
    keep = 1 if k in adds.values() else 0; n += 1
    if name in ("CONV_2D", "DEPTHWISE_CONV_2D"):
        x = tflite.Conv2DOptions() if name == "CONV_2D" else tflite.DepthwiseConv2DOptions(); x.Init(o.BuiltinOptions().Bytes, o.BuiltinOptions().Pos)
        w, b = raw(i[1], np.uint8), raw(i[2], np.int32).astype(np.float32) * np.float32(scale(i[2])[0]); ws, wz = scale(i[1])
        deep = name != "CONV_2D"; c_in, c_out = (w.shape[3], w.shape[3]) if deep else (w.shape[3], w.shape[0])
        body += struct.pack("<7I3f", 2 if deep else 1, keep, w.shape[1], x.StrideH(), c_in, c_out, wz, ws, lo, hi) + w.tobytes() + b"\0" * (-w.size % 4) + b.astype("<f4").tobytes()
    else: body += struct.pack("<7I3f", 3 if name == "ADD" else 4, keep, 0, 0, 0, 0, 0, 0, lo, hi)
close = "\n".join(names).encode(); wide = "\n".join(word).encode()
text = struct.pack("<II", len(close), len(wide)) + close + wide
head = b"SHPI" + struct.pack("<IIII", 1, n, len(names), len(body))
open(out, "wb").write(head + body + of.tobytes() + text)
print(n, "steps,", sum(of > 0), "things in", len(word), "words,", len(head + body + text) + len(of), "bytes")
