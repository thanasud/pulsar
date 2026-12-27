# Pre-formatted food block, version 1

A food block is how a dish planned in a chat with ChatGPT, Claude or Gemini reaches NOOP's food log. The wearer
gives the chat NOOP's template once (in ChatGPT's custom instructions or a project, a Claude project, a Gemini
Gem), then asks for a dish "for NOOP" and pastes the answer into **Log food › Paste pre-formatted food**, or hands
it to the **Log food from text** shortcut (iOS) or shares it to NOOP (Android).

The chat never computes nutrients for NOOP. It names each ingredient, its raw or dry weight and a German search
name. NOOP finds the food in the wearer's own foods first, then in the BLS and the installed packs, and takes every
nutrient from there. The values per 100 g a block may carry are a check on the food NOOP chose and are never
stored. A block is never logged without a preview unless every line is sure (see [Matching](#matching)).

Code: `FoodBlockFormat` and `FoodBlock` (`Packages/StrandCore/Sources/StrandCore/Food/FoodBlock.swift`), the
matching in `FoodBlockMatch`, the preview and the log in `FoodBlockImport`, pots in `FoodPot`.

**Every example in this document is a test case.** `FoodBlockFormatDocTests` reads each `noop-example` block below
together with the `noop-expect` block after it, and checks that the template the app offers is the one quoted
here. A change of format that is not written down here fails that test.

## Shape

```
NOOP-ESSEN v1
Name: <dish>
Portionen: <servings>
Gegessen: <when, optional>
Mahlzeit: <meal, optional>
- <ingredient> | Suche: <German search name> | <amount> | <state> | Marke: <brand> | pro 100 g: <check values>
ENDE
```

- **Header.** `NOOP-ESSEN v1` (German template) or `NOOP-FOOD v1` (English template); both are read whatever the
  app language. The version is required. A block of a version this NOOP does not read is refused whole, never
  read in part. A text without any header holds no block.
- **End.** `ENDE` or `END`. A block also ends at the next header or at the end of the text.
- **Head fields**, one per line, `Key: value`, in any order before or between the ingredients:
  - `Name:` (`Dish:`) the dish.
  - `Portionen:` (`Servings:`) how many portions the ingredients make, decimals allowed (`4,5`, `4.5`). A block
    without it is one meal eaten whole (1 serving): a single plate. NOOP logs it as one dish under the block's
    name, in the diary and as one meal in Apple Health or Health Connect, but saves no pot or recipe the lists
    show; the wearer can keep it as a dish of its own from the diary ("Save as dish"). The same plate pasted again
    is the same dish. A block of more servings is a pot: saved, and the portions eaten logged from it.
  - `Gegessen:` (`Eaten:`) optional: `12:30`, `12.30 Uhr`, `19 Uhr`, `gestern 19:00`, `vorgestern 8:15`,
    `yesterday 7:00 pm`, `2026-12-15 19:00` or `15.12.2026 19:00`. Without it, or when it does not read, the block
    counts as eaten when it is logged. A portion taken from a saved pot later carries the time it is logged at.
  - `Mahlzeit:` (`Meal:`) optional: Frühstück, Mittagessen, Abendessen (Abend), Snack, or breakfast, lunch,
    dinner, snack.
- **Ingredient lines** start with a bullet (`-`, `*`, `•`, `1.`) or carry a `|`. Inside a block every other line
  that is not a head field is read as an ingredient too, its amount taken from its end (`Haferflocken 50 g`), so
  nothing the chat wrote is lost: a line NOOP cannot place shows red until the wearer settles it or leaves it out.
  A Markdown table works as well: its header row names the columns (`Zutat`/`Ingredient`, `Suche`/`Search`,
  `Menge`/`Amount`, `Zustand`/`State`, `Marke`/`Brand`, `Produkt`/`Product`, `pro 100 g`/`per 100 g`), its
  `|---|` row is skipped, and a row whose ingredient cell is empty takes its search name instead. The first field is the ingredient
  as the chat named it, in any language; it is what the preview shows. The other fields come in any order, each
  known by its key or its shape:
  - `Suche:` (`Search:`) the German search name NOOP looks the food up with, plain and with its state, for
    example `Hähnchenbrust roh`, `Teigwaren Vollkorn trocken`. Without it NOOP searches with the first field.
  - the amount: `500 g`, `0,5 kg`, `250 ml`, `1,5 l`. Kilograms and litres become grams and millilitres. `1.200 g`
    and `1,200 g` (one separator followed by exactly three digits) are twelve hundred grams.
  - the state: `roh`/`raw`, `trocken`/`dry`, `gekocht`/`cooked`. Without it the food counts as sold.
  - `Marke:` (`Brand:`) and `Produkt:` (`Product:`) optional, to find the wearer's own product.
  - `pro 100 g:` (`per 100 g:`) optional check values: `110 kcal, 23 g Eiweiß, 2 g Fett, 0 g KH` (protein, fat,
    carbs; English words are read as well, in either order of number and word).
- **Pieces are never guessed.** `2 EL`, `1 Stück`, `1 Packung`, `1 tbsp` are read as pieces: the line is not sure
  (yellow) until the wearer gives grams. A line without an amount cannot be logged (red).
- **Around the block.** Everything outside a block is ignored: the chat's words before and after, Markdown code
  fences, bold text, quote marks. A code fence that closes ends the block. Two blocks in one text are two blocks; the preview offers both with the last one
  chosen, since a chat that corrects itself writes the correction last.

## Matching

Each line is matched without the coach, in a fixed order: the wearer's own foods and recipes first, then the BLS,
then the installed packs (`FoodLibrary.search`). A line is

- **green (sure)** when it hits one of the wearer's own products, or when the name matches and the check values
  lie within the tolerance of the food chosen,
- **yellow (check)** when the check values differ clearly, when there are none to check against, or when the
  amount is a piece,
- **red (unresolved)** when nothing is found or the amount is missing.

A name alone, however exact, never makes a table food green; only check values that agree do.

Among the table's foods, the plainest row whose name holds every search word comes first. Chat words the table
writes otherwise are rewritten first ("Vollkornreis" as "Reis unpoliert", "Spaghetti" as "Teigwaren eifrei",
"Butter" as "Süßrahmbutter"). The state the line names picks the row: "gekocht" the boiled one, "Dose",
"Konserve" or "abgetropft" the tinned one, "TK" the frozen one, "roh" and "trocken" the raw one. A dish ("Suppe",
"Auflauf", "Salat"), a cake, biscuit or sweet the line only names a part of ("Butter" in "Butterzwieback",
"Vollkorn" in "Vollkornkeks"), and a word only after "mit" rank last, unless the line names that dish itself.

A red line is never logged. It is resolved by a barcode, an own product, a search, or, as the last choice, "Use the
chat's values", which keeps an own product marked as estimated. NOOP never quietly takes the next best food.

## Template

The app offers this text (`FoodBlockFormat.template(language:)`), German for a German app and English for every
other language.

<!-- template:de -->
```text
Wenn ich „für NOOP“ schreibe, gib mir die Endfassung des Gerichts als genau einen Block in diesem Format:

NOOP-ESSEN v1
Name: <Name des Gerichts>
Portionen: <Anzahl Portionen, Dezimalzahl erlaubt, z. B. 4,5>
Gegessen: <nur wenn ich eine Zeit nenne: HH:MM oder gestern HH:MM>
Mahlzeit: <nur wenn ich sie nenne: Frühstück, Mittagessen, Abendessen oder Snack>
- <Zutat wie im Chat> | Suche: <deutscher Name wie in einer Nährwerttabelle, mit Zustand> | <Menge> g | <roh, trocken oder gekocht> | Marke: <nur wenn bekannt> | pro 100 g: <kcal> kcal, <Eiweiß> g Eiweiß, <Fett> g Fett, <Kohlenhydrate> g KH
ENDE

Regeln:
- Nur die Endfassung des Gerichts, keine früheren Varianten aus dem Chat.
- Eine Zeile pro Zutat. Mengen immer in Gramm, Getränke in ml, roh oder trocken gewogen, nie gekocht.
- Stückangaben wie 1 Zwiebel oder 1 EL Öl rechnest du selbst in Gramm um.
- Suche ist immer deutsch und schlicht, z. B. Hähnchenbrust roh, Teigwaren Vollkorn trocken, Zwiebel roh.
- Die Werte pro 100 g sind nur eine Kontrolle. NOOP nimmt die Nährwerte aus seiner eigenen Tabelle.
- Lass eine Angabe weg, wenn du sie nicht kennst, aber nie die Menge.
```
<!-- /template:de -->

<!-- template:en -->
```text
When I write "for NOOP", give me the final version of the dish as exactly one block in this format:

NOOP-FOOD v1
Name: <name of the dish>
Servings: <number of servings, decimals allowed, e.g. 4.5>
Eaten: <only if I name a time: HH:MM or yesterday HH:MM>
Meal: <only if I name it: breakfast, lunch, dinner or snack>
- <ingredient as in the chat> | Search: <German name as in a German food composition table, with its state> | <amount> g | <raw, dry or cooked> | Brand: <only if known> | per 100 g: <kcal> kcal, <protein> g protein, <fat> g fat, <carbs> g carbs
END

Rules:
- Only the final version of the dish, none of the earlier variants in the chat.
- One line per ingredient. Amounts always in grams, drinks in ml, weighed raw or dry, never cooked.
- Convert pieces such as 1 onion or 1 tbsp oil to grams yourself.
- Search is always German and plain, e.g. Hähnchenbrust roh, Teigwaren Vollkorn trocken, Zwiebel roh.
- The values per 100 g are only a check. NOOP takes the nutrients from its own table.
- Leave out what you do not know, but never the amount.
```
<!-- /template:en -->

## Examples

Each `noop-example` is read by the parser; the `noop-expect` after it is what it must read. In the expectation a
line lists only the fields it has; `eaten` is `HH:MM`, `-1d HH:MM` for a day before today, or `yyyy-MM-dd HH:MM`.

### A pot with every field

```noop-example
NOOP-ESSEN v1
Name: Hähnchen-Pilz-Topf
Portionen: 5
- Hähnchenbrust | Suche: Hähnchenbrust roh | 1200 g | roh | pro 100 g: 110 kcal, 23 g Eiweiß, 2 g Fett, 0 g KH
- Naturreis | Suche: Reis unpoliert trocken | 400 g | trocken | pro 100 g: 350 kcal
- Skyr | Suche: Skyr natur | 250 g | Marke: Arla
ENDE
```

```noop-expect
{"blocks": [{"name": "Hähnchen-Pilz-Topf", "servings": 5, "lines": [
  {"original": "Hähnchenbrust", "search": "Hähnchenbrust roh", "amount": 1200, "unit": "g", "state": "raw",
   "kcal": 110, "protein": 23, "fat": 2, "carbs": 0},
  {"original": "Naturreis", "search": "Reis unpoliert trocken", "amount": 400, "unit": "g", "state": "dry", "kcal": 350},
  {"original": "Skyr", "search": "Skyr natur", "amount": 250, "unit": "g", "brand": "Arla"}]}], "issues": []}
```

### Decimal comma and point, kilograms, litres, millilitres, thousands

```noop-example
NOOP-FOOD v1
Name: Bolognese
Servings: 4.5
- lean ground beef 10 % fat | Search: Rinderhackfleisch mager roh | 0,8 kg | raw
- passata | Search: Tomaten passiert | 0.7 l
- milk | Search: Milch 3,5 % Fett | 250 ml
- pasta | Search: Teigwaren trocken | 1.200 g | dry
END
```

```noop-expect
{"blocks": [{"name": "Bolognese", "servings": 4.5, "lines": [
  {"original": "lean ground beef 10 % fat", "search": "Rinderhackfleisch mager roh", "amount": 800, "unit": "g", "state": "raw"},
  {"original": "passata", "search": "Tomaten passiert", "amount": 700, "unit": "ml"},
  {"original": "milk", "search": "Milch 3,5 % Fett", "amount": 250, "unit": "ml"},
  {"original": "pasta", "search": "Teigwaren trocken", "amount": 1200, "unit": "g", "state": "dry"}]}], "issues": []}
```

### Portions with a decimal comma, a time yesterday and a meal

```noop-example
NOOP-ESSEN v1
Name: Nudelauflauf
Portionen: 4,5
Gegessen: gestern 19:00
Mahlzeit: Abendessen
- Penne | Suche: Teigwaren trocken | 400 g | trocken
ENDE
```

```noop-expect
{"blocks": [{"name": "Nudelauflauf", "servings": 4.5, "eaten": "-1d 19:00", "meal": "dinner", "lines": [
  {"original": "Penne", "search": "Teigwaren trocken", "amount": 400, "unit": "g", "state": "dry"}]}], "issues": []}
```

### Text before and after, Markdown around the block

````noop-example
Gerne, hier ist dein Frühstück:

```
**NOOP-ESSEN v1**
**Name:** Frühstück
**Portionen:** 1
**Gegessen:** 07:30
**Mahlzeit:** Frühstück
1. Haferflocken | Suche: Haferflocken | 50 g
2. Banane | Suche: Banane roh | 120 g | roh
ENDE
```

Guten Appetit!
````

```noop-expect
{"blocks": [{"name": "Frühstück", "servings": 1, "eaten": "07:30", "meal": "breakfast", "lines": [
  {"original": "Haferflocken", "search": "Haferflocken", "amount": 50, "unit": "g"},
  {"original": "Banane", "search": "Banane roh", "amount": 120, "unit": "g", "state": "raw"}]}], "issues": []}
```

### Two blocks in one text

```noop-example
NOOP-ESSEN v1
Name: Erste Fassung
Portionen: 3
- Feta | 1 Packung
ENDE
Bitte alles in Gramm. Gerne, hier korrigiert:
NOOP-ESSEN v1
Name: Zweite Fassung
Portionen: 3
- Feta | Suche: Feta | 200 g
ENDE
```

```noop-expect
{"blocks": [
  {"name": "Erste Fassung", "servings": 3, "lines": [{"original": "Feta", "amount": 1, "unit": "piece", "pieceWord": "Packung"}]},
  {"name": "Zweite Fassung", "servings": 3, "lines": [{"original": "Feta", "search": "Feta", "amount": 200, "unit": "g"}]}],
 "issues": []}
```

### Missing portions: one meal eaten whole

```noop-example
NOOP-ESSEN v1
Name: Teller
- Skyr | Suche: Skyr natur | 250 g
ENDE
```

```noop-expect
{"blocks": [{"name": "Teller", "servings": 1, "servingsStated": false, "lines": [
  {"original": "Skyr", "search": "Skyr natur", "amount": 250, "unit": "g"}]}], "issues": []}
```

### Pieces and a missing amount are read, never guessed

```noop-example
NOOP-ESSEN v1
Name: Auflauf
Portionen: 3
- Zwiebeln | 2 Stück
- Öl | 1 EL
- Brokkoli
ENDE
```

```noop-expect
{"blocks": [{"name": "Auflauf", "servings": 3, "lines": [
  {"original": "Zwiebeln", "amount": 2, "unit": "piece", "pieceWord": "Stück"},
  {"original": "Öl", "amount": 1, "unit": "piece", "pieceWord": "EL"},
  {"original": "Brokkoli"}]}], "issues": []}
```

### A Markdown table, as some chats write the ingredients

```noop-example
NOOP-ESSEN v1
Name: Hähnchen mit Reis
Portionen: 2
| Zutat | Suche | Menge | Zustand | pro 100 g |
|---|---|---|---|---|
| Hähnchenbrust | Hähnchenbrust roh | 400 g | roh | 110 kcal, 23 g Eiweiß |
| Basmati | Reis parboiled trocken | 150 g | trocken | |
ENDE
```

```noop-expect
{"blocks": [{"name": "Hähnchen mit Reis", "servings": 2, "lines": [
  {"original": "Hähnchenbrust", "search": "Hähnchenbrust roh", "amount": 400, "unit": "g", "state": "raw", "kcal": 110, "protein": 23},
  {"original": "Basmati", "search": "Reis parboiled trocken", "amount": 150, "unit": "g", "state": "dry"}]}], "issues": []}
```

### An English table without a separator row, and a row with an empty first cell

```noop-example
NOOP-FOOD v1
Name: Oats
| Ingredient | Search | Amount |
| Oats | Haferflocken | 60 g |
| | Milch 1,5 % Fett | 200 ml |
END
```

```noop-expect
{"blocks": [{"name": "Oats", "servings": 1, "servingsStated": false, "lines": [
  {"original": "Oats", "search": "Haferflocken", "amount": 60, "unit": "g"},
  {"original": "Milch 1,5 % Fett", "search": "Milch 1,5 % Fett", "amount": 200, "unit": "ml"}]}], "issues": []}
```

### Plain lines inside a block are ingredients, never lost

```noop-example
NOOP-ESSEN v1
Name: Bowl
- Skyr | Suche: Skyr natur | 250 g
Zutaten
Haferflocken 50 g
1. Heidelbeeren | 100 g
Guten Appetit!
ENDE
```

```noop-expect
{"blocks": [{"name": "Bowl", "servings": 1, "servingsStated": false, "lines": [
  {"original": "Skyr", "search": "Skyr natur", "amount": 250, "unit": "g"},
  {"original": "Haferflocken", "amount": 50, "unit": "g"},
  {"original": "Heidelbeeren", "amount": 100, "unit": "g"},
  {"original": "Guten Appetit!"}]}], "issues": []}
```

### A closing code fence ends the block

````noop-example
```
NOOP-ESSEN v1
Name: Teller
- Skyr | Suche: Skyr natur | 250 g
```
Lass es dir schmecken!
````

```noop-expect
{"blocks": [{"name": "Teller", "servings": 1, "servingsStated": false, "lines": [
  {"original": "Skyr", "search": "Skyr natur", "amount": 250, "unit": "g"}]}], "issues": []}
```

### Nonsense holds no block

```noop-example
Hier ist ein leckeres Rezept für dich: Nudeln mit Soße, schmeckt super!
- 500 g Nudeln
- Soße nach Geschmack
```

```noop-expect
{"blocks": [], "issues": ["noHeader"]}
```

### A header without ingredients

```noop-example
NOOP-ESSEN v1
Name: Leer
Portionen: 2
ENDE
```

```noop-expect
{"blocks": [], "issues": ["noIngredients Leer"]}
```

### A version this NOOP does not read

```noop-example
NOOP-ESSEN v2
Name: Zukunft
Portionen: 2
- Reis | Suche: Reis poliert trocken | 300 g | trocken
ENDE
```

```noop-expect
{"blocks": [], "issues": ["unsupportedVersion 2"]}
```

## Test chats

Four shortened cooking chats in the style of real ones live in [`docs/food-block-chats/`](food-block-chats/)
(`chat1-meal-prep.txt` to `chat4-two-blocks.txt`). Each is pasted whole, as a wearer would paste the chat's last
answer or the whole conversation; `FoodBlockChatTests` checks what each must give: the final version only, the
matched foods and their colours, the portions, the score groups and the journal.

## Versions

| Version | Date | Change |
|---|---|---|
| 1 | 2026-12-16 | First version. |

A new version is written here first, with its examples, and the template follows. NOOP keeps reading every
version it ever read.
