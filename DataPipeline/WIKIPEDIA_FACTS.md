# Facts read from Wikipedia (`wikipedia_facts/`)

Datasets cover vertebrates well, but insects, spiders, molluscs and other invertebrates
(about 80 % of the catalog) have almost nothing beyond colours. This dataset fills the
gap: an AI model reads an animal's English Wikipedia article and writes down what the
article states, in the fields below. The result is committed as
`DataPipeline/wikipedia_facts/` (20 files, by taxon id), reviewed like code, and merged into the catalog by
`build_traits.py` (a dataset value always wins over a Wikipedia value).

Workflow (`wikipedia_facts.py`):

1. `python3 wikipedia_facts.py download` fetches the English article of every catalog
   animal, 50 per request (Wikipedia throttles one-by-one requests), converts the
   wikitext to plain text (measurements in `{{convert}}` are kept) and keeps articles of
   at least 150 words in `.cache/wikipedia_articles/`.
2. `python3 wikipedia_facts.py prepare w002 --count 500` writes the next wave to
   `.cache/waves/w002/`: batches of at most 12 animals and 15,000 words, most observed
   animals first. `--region country:TH` (or `continent:asia`) orders by observations in
   that region and takes its top `--count` animals, skipping those already done.
   `--scope continent=1000,country=500` takes the next `--count` animals out of every
   continent's top 1000 and every country's top 500, best regional rank first.
   `--groups Insecta,Arachnida,Mollusca,OtherAnimalia` keeps only those iconic groups;
   `--per-group 1000` takes the 1000 most observed animals (with an article) of every
   iconic group, `--top 10000` the 10,000 most observed overall.
3. One reader per batch (Sonnet, see below) reads each article and writes
   `out_NNN.jsonl` next to its batch, following this specification.
4. `python3 wikipedia_facts.py merge .cache/waves/w002/out_*.jsonl` checks every line
   against the rules below (unknown codes, numbers out of range, quotes that are not in
   the article) and adds the valid ones; `touch .cache/waves/w002/merged` marks the wave
   as done. Then run `build_traits.py` (notes go to `AnimalNotes.sqlite`).

Readers: a comparison on 25 animals found Haiku about as good as a larger model (168
of 247 fields identical, more facts found, two clear mistakes), so waves 1–5 used Haiku.
From wave 6 on, readers use Sonnet: on the same 12 animals it found as many facts with
better quotes and 40 notes instead of 24, at half the tokens; over wave 6 it averaged 9.0
facts per animal against Haiku's 6.7, with no quotes dropped.

Review: after wave 7, Opus read the facts and notes of all 3,359 animals (without the
articles) and flagged 253 implausible values; a second Opus pass checked each against its
article and kept 51, removed 108 and corrected 94 (with new quotes). Most were conventions
rather than misreadings: `birth` against the life cycle (dragonflies `eggs`, butterflies and
tadpoles `larvae`), a single wing's length as `wingspan_cm`, a female's lifetime eggs as
`young`, a record age as `lifespan_typical_y`, `larval_diet` on birds, mate guarding as
`parental_care`, and `lifestyle` from a burrow or nest. The reader instructions now list
these.

Licence: the articles are CC BY-SA 4.0. The dataset stores facts and short notes written
in our own words, not article text; the app credits Wikipedia as the source.

## Rules for the reader

- **Only what the article says.** No outside knowledge, no guessing from related
  species. If the article doesn't say it, leave the field out. An empty record is fine.
- **The species itself.** Skip statements about the genus, other species, or one
  subspecies only. Statements about "most species of the genus" don't count.
- **Adults, unless the field says otherwise.** Sizes are adult sizes.
- **Every number and every code needs evidence**: a quote of at most 20 words copied
  exactly from the article, in `evidence` under the field's name. When the values are
  spread over several sentences, give a list of up to three such quotes.
- **One bound is enough**: "up to 2 cm" is `[2, 2]`; "less than 30 cm" too.
- **Several castes or both sexes**: ranges span all adults (workers to queens, males and
  females); the difference goes into `sex_size` and a `sexes` note.
- **Units**: lengths in cm, mass in g, durations as stated in the field name. Convert
  ranges to the field's form (see "range" below). Imperial units: use the metric value
  the article gives, or convert.
- **Notes are written in our own words**, one sentence each, at most 160 characters,
  in English and in German (natural German, not word by word). No numbers that aren't in
  the article, no "Wikipedia says".

## Record

One JSON object per line:

```json
{
  "taxon_id": 48662,
  "name": "Danaus plexippus",
  "article": {"language": "en", "title": "Monarch butterfly", "revision": 1234567890},
  "facts": { "...": "see fields" },
  "evidence": { "field": "exact quote from the article" },
  "notes": {
    "en": [{"kind": "notable", "text": "..."}],
    "de": [{"kind": "notable", "text": "..."}]
  }
}
```

`taxon_id`, `name` and `article` are filled in from the batch file. If the article turns
out not to be about this species (a genus page, a different animal), write
`"facts": {}` and `"skip": "reason"`.

## Fields (`facts`)

A *range* is `[min, max]` (equal numbers if the article gives one value). Codes are
lists, main one first.

| field | type | meaning |
|---|---|---|
| `length_cm` | range | adult body length (insects: body; butterflies and moths: use `wingspan_cm`; snails: shell) |
| `wingspan_cm` | range | wingspan (birds, bats, insects) |
| `mass_g` | range | adult mass |
| `sex_size` | `male_larger` \| `female_larger` \| `similar` | which sex is bigger |
| `sex_looks` | `different` \| `similar` | whether the sexes look different |
| `colors` | codes | `black, white, grey, brown, orange, red, yellow, green, blue, purple, pink` — the adult's main colours, max 4 |
| `patterns` | codes | `spots, stripes, bands, mottled, iridescent` (iridescent = metallic or shimmering) — of the whole animal, not a small mark on one sex |
| `habitats` | codes | `forest, woodland, shrubland, grassland, desert, rock, wetland, freshwater, coast, sea, reef, urban` (urban = towns, gardens and farmland) |
| `lifestyle` | codes | `ground, trees, water, air, underground` — where it spends its active time |
| `activity` | codes | `day, twilight, night` |
| `diet` | codes | adult diet: `invertebrates, vertebrates, fish, carrion, fruit, seeds, nectar, plants, plankton, fungi, detritus, blood, omnivore` (plants = leaves, grass, sap, wood; detritus = dung, dead plant matter, decaying matter) |
| `larval_diet` | codes | same codes, for larvae, caterpillars, nymphs or tadpoles when they eat something else |
| `social` | `solitary` \| `pairs` \| `groups` \| `colonies` | colonies = social insects or colonial nesting |
| `group_size` | range | usual group or colony size |
| `migration` | `sedentary` \| `partial` \| `migratory` | |
| `hibernates` | `true` | hibernates, overwinters dormant, or goes into diapause or torpor — in any life stage (eggs, larvae, pupae or adults) |
| `life_cycle` | `complete` \| `incomplete` \| `direct` | insects: egg-larva-pupa-adult (complete) or egg-nymph-adult (incomplete; a nymph may be called naiad); `direct` = young look like small adults (spiders, snails) |
| `birth` | `eggs` \| `live` \| `larvae` | `larvae` = eggs hatch into larvae, caterpillars, maggots or tadpoles (amphibians, insects with a complete life cycle); `eggs` for insects whose young are nymphs; `live` when the young are born alive |
| `young` | range | eggs or young per clutch, egg mass or litter — not the total a female lays in her life or season |
| `broods_per_year` | range | clutches, litters or generations per year |
| `incubation_d` | range | days from laying to hatching |
| `gestation_d` | range | days of pregnancy (live-bearing animals only) |
| `development_d` | range | days from egg (or birth) to adult; for larvae that take years, use days too (3 years = 1095) |
| `maturity_d` | range | age at sexual maturity in days (convert months × 30.4, years × 365) |
| `parental_care` | `none` \| `female` \| `male` \| `both` \| `cooperative` | who looks after eggs or young (carrying or guarding eggs counts); `cooperative` = helpers besides the parents; social insects whose workers raise the brood = `cooperative` |
| `lifespan_max_y` | number | maximum recorded age in years (wild or captive) |
| `lifespan_typical_y` | range | usual lifespan in the wild, whole life |
| `adult_lifespan_d` | range | how long the adult stage lives, in days (insects, short-lived animals) |
| `danger` | codes | `venomous, stings, bites, poisonous` (stings also covers stinging or irritating hairs) — only when the article says it is a risk to people or that it is venomous or poisonous; harmless species get nothing. `bites` only when the article says its bite harms people: painful, injuring, venomous or spreading disease (a mere mention that it bit someone, or bites prey, doesn't count) |

## Notes (`notes`)

At most four per language, same order in both languages. `kind`:

- `sexes` — how males and females differ (looks, size, behaviour), when notable.
- `defence` — camouflage, mimicry, warning colours, spines, chemical defence.
- `behaviour` — how it lives, hunts, courts, builds, communicates.
- `notable` — anything a person watching the animal would find remarkable: records,
  unusual abilities, symbioses, human uses or conflicts.

Good: "Males fight for females by wrestling with their antler-like jaws." Bad: "It is a
beetle." (obvious), "The species was described by Linnaeus in 1758." (not about the
animal's life), anything copied from the article.
