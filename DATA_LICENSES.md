# Data sources and licences

The plan: the base app stays free and open source, and some features may later be sold as
in-app purchases (for example a life list with more than 10 animals). **An app that sells
in-app purchases counts as commercial use**, even if the data itself is never sold. So every
source is checked against two questions:

- **Free app (now):** may the app show it?
- **With in-app purchases:** may it still show it?

Checked December 2026, from each dataset's repository page or the licence in the download.
Licences can change; check again before adding in-app purchases.

## Summary

| Status | Sources |
|---|---|
| Fine now and with in-app purchases (credit the source) | iNaturalist taxonomy and range maps, BioCLIP 2, WCVP, GRIIS, GloBI, GARD, USDA PLANTS, WoRMS, Natural Earth, Wikidata, Wikipedia, AVONET, EltonTraits, PanTHERIA, Amniote, AmphiBIO, Meiri 2018, Dale et al. 2015, Han et al. 2026, LepTraits 1.0, RESOLVE Ecoregions, COMBINE, AnAge, SquamBase, bird nest database, Co-BreeD |
| Fine now, **must change before in-app purchases** | FishBase (CC BY-NC), iNaturalist photos and sounds with NC licences |
| Never shown | iNaturalist photos and sounds without a licence ("all rights reserved") |
| Accepted | Using the iNaturalist API and its open data exports (photos still follow each photo's own licence) |
| Not used | Animal Diversity Web (CC BY-NC-SA), IUCN Red List data and API (non-commercial without a licence), EOL trait export (no overall licence), FungalTraits and FUNGuild (no licence) |

## Bundled in the app (catalog, range maps, characteristics)

| Source | Used for | Licence | With in-app purchases | Where checked |
|---|---|---|---|---|
| iNaturalist taxonomy (DwC-A) | names, classification, common names | No restriction claimed: "Taxonomic information should not represent creative work and thus may not be subject to intellectual property restrictions" | Yes | `eml.xml` in the archive |
| iNaturalist Open Range Maps | range maps, which animals live where | CC BY 4.0 | Yes, credit iNaturalist | iNaturalist range map page |
| iNaturalist observation counts (API and open data) | sorting by how often animals are seen; flowering, fruiting and mushroom seasons and animal seasons (observations per month); how often a species is seen around a place (photo ID) | Counts of CC0/CC BY/CC BY-NC observations; numbers, not creative work | Yes | — |
| WCVP, World Checklist of Vascular Plants (Kew) | plant growth forms ("All Trees"), native and introduced plants per country (distributions) | CC BY 4.0 | Yes, credit Kew | catalogueoflife.org/data/dataset/2232, GBIF |
| GRIIS, Global Register of Introduced and Invasive Species (IUCN SSC ISSG) | introduced and invasive animals and plants per country | CC BY 4.0 (289 country lists), CC0 (3) | Yes, credit GRIIS | griis.org, GBIF |
| GloBI, Global Biotic Interactions (Zenodo 3950589) | food web: what eats what, flower visits, hosts and parasites | CC0 (the data product; GloBI asks to credit the original datasets, listed in its citations file) | Yes, credit GloBI | globalbioticinteractions.org, Zenodo |
| GARD 1.7, Global Assessment of Reptile Distributions (Roll et al. 2017; Caetano et al. 2022; Zenodo 6499637) | range maps of 3,126 reptiles the geomodel has none for | CC0 | Yes, credit GARD | Zenodo |
| USDA PLANTS characteristics (NRCS) | flower and fruit colour, height, toxicity, evergreen, 1,828 plants | Public domain (US government) | Yes, credit USDA NRCS | plants.usda.gov |
| WoRMS, World Register of Marine Species | habitat and body length of aquatic animals | CC BY 4.0 | Yes, credit WoRMS Editorial Board | marinespecies.org |
| Animal Sound Archive, Museum für Naturkunde Berlin (via GBIF dataset b7ec1bf8) | up to 6 recordings for species with fewer than 5 others; streamed, not bundled | Per recording, mostly CC BY-NC-SA | Only with `allowsNonCommercial` for NC ones; recordist shown | GBIF |
| Xeno-canto recordings (via its GBIF datasets for birds, frogs and Orthoptera) | up to 8 MP3 recordings for birds and frogs with fewer than 5 iNaturalist recordings and for grasshoppers and crickets; streamed, not bundled | Per recording, mostly CC BY-NC-SA | Only with `allowsNonCommercial` for NC ones; recordist and XC number shown | GBIF |
| BioCLIP 2 (Imageomics) | photo identification model (image encoder, converted to Core ML) | MIT | Yes, keep the MIT notice | huggingface.co/imageomics/bioclip-2 |
| TreeOfLife-200M text embeddings (Imageomics) | species embeddings for photo identification | MIT (with the model) | Yes | huggingface.co/datasets/imageomics/TreeOfLife-200M |
| Natural Earth | country borders | Public domain | Yes | naturalearthdata.com |
| Wikidata | ids in other databases, Wikipedia titles, Red List category, plant uses (P1672/P1582) | CC0 | Yes | wikidata.org |
| AVONET (Tobias et al. 2022) | bird mass, habitat, open/dense habitat, migration, lifestyle, diet | CC BY 4.0 | Yes, credit | figshare |
| EltonTraits 1.0 (Wilman et al. 2014) | foraging, diet, activity of birds and mammals | CC0 | Yes | figshare 10.6084/m9.figshare.c.3306933 |
| PanTHERIA (Jones et al. 2009) | mammal life history | CC0 | Yes | figshare 10.6084/m9.figshare.c.3301274 |
| Amniote Life History Database (Myhrvold et al. 2015) | sizes, life history | CC0 | Yes | figshare 10.6084/m9.figshare.c.3308127 |
| COMBINE (Soria et al. 2021) | mammal life history, group size, hibernation, weaning, elevation | CC BY 4.0 | Yes, credit | figshare 10.6084/m9.figshare.13028255 |
| AnAge (HAGR, de Magalhães) | lifespans and life history of about 4,600 animals | CC BY 3.0: "free for all purposes, including commercial … provided you mention the use of HAGR" | Yes, credit | genomics.senescence.info/legal.html |
| AmphiBIO (Oliveira et al. 2017) | amphibian traits | CC BY 4.0 | Yes, credit | figshare |
| SquamBase 1.0 (Meiri 2024) | size, activity, lifestyle, breeding, lifespan, elevation of all lizards and snakes | CC0 | Yes | Zenodo 10602503 |
| Global bird nest traits (Chia et al. 2023) | nest type and site, brood parasites of 9,248 birds | CC BY 4.0 | Yes, credit | Zenodo 10128906 |
| Co-BreeD (Ben Mocha et al. 2025) | which birds and mammals breed cooperatively (162 species) | CC BY 4.0 | Yes, credit | Zenodo 14697198 |
| Facts read from English Wikipedia (`wikipedia_facts/`) | diet, life cycle, lifespan, social life … and short notes, read by an AI model | Facts and own-words notes from CC BY-SA 4.0 articles | Yes, credit Wikipedia | — |
| Meiri 2018, lizard life history | lizard habitat, reproduction | CC0 | Yes | Zenodo 4942721 |
| Dale et al. 2015, plumage scores | male/female plumage | CC0 | Yes | Zenodo 5006927 |
| Han, Huang and Liu 2026, bird plumage colours | bird colour tags derived from published colour proportions | CC0 | Yes | [Dryad](https://doi.org/10.5061/dryad.70rxwdc6s) |
| LepTraits 1.0 (Shirey et al. 2022) | butterfly wingspans | CC0 | Yes | [Figshare release](https://doi.org/10.6084/m9.figshare.19874602.v1) |
| AnimalTraits (Herberstein et al. 2022) | body mass | CC0 | Yes | [Zenodo release](https://doi.org/10.5281/zenodo.6468938) |
| Gossner et al. 2015 | arthropod body length | CC0 | Yes | [Dryad release](https://doi.org/10.5061/dryad.53ds2) |
| OdonTraits Europe | adult dragonfly and damselfly length, documented male colours | CC BY 4.0 | Yes, credit | [Zenodo release](https://doi.org/10.5281/zenodo.17248815) |
| TetrapodTraits | documented activity and microhabitat | CC BY 4.0 | Yes, credit | [Zenodo release](https://doi.org/10.5281/zenodo.10530618) |
| EuPollTrait | hoverfly body length, adult habitat and larval diet of bees and hoverflies | CC BY 4.0 | Yes, credit | [Zenodo release](https://doi.org/10.5281/zenodo.18032357) |
| Mammola et al., World Spider Trait Database contribution on subterranean spiders | spider body length and obligate subterranean lifestyle | CC BY 4.0 | Yes, credit | [Figshare release](https://doi.org/10.6084/m9.figshare.16574255.v4) |
| TraitCH 2.0, raw spider table | spider body length, activity, moisture and light | CC BY 4.0 | Yes, credit | [Zenodo release](https://doi.org/10.5281/zenodo.15063844) and its source metadata for Pekár, Gossner, Logghe and Mammola |
| Lavaniegos-Puebla, Rincón-Rubio, and Gonzalez-Voyer 2024 | bird parental care | CC0 | Yes | [Dryad release](https://doi.org/10.5061/dryad.wh70rxwx2) |
| RESOLVE Ecoregions 2017 | biomes | CC BY 4.0 | Yes, credit | ecoregions.appspot.com |
| FishBase v25.04 | fish length, weight, water, depth, danger, lifespan | **CC BY-NC 3.0** | **No.** Remove `load_fishbase` from `build_traits.py` (or get written permission from FishBase) before in-app purchases | fishbase.se |
| Wikipedia (English, read by `build_traits.py`) | colours, patterns, wingspan | CC BY-SA 4.0. Facts read from the text, not text itself | Yes | — |

## Loaded at runtime

| Source | Used for | Licence | With in-app purchases |
|---|---|---|---|
| Wikipedia articles (all app languages) | full article text, offline copies | CC BY-SA 4.0 (credit and link shown in the reader) | Yes. CC BY-SA allows commercial use; the text stays CC BY-SA and keeps its credit |
| iNaturalist Wikipedia summaries | "About" text | CC BY-SA (Wikipedia) | Yes, as above |
| iNaturalist photos | animal photos, gallery | **Each photo has its own licence.** In a sample of the 60 most observed animals: default photos were CC BY-NC 31, no licence 8, CC BY-SA 6, CC BY-NC-SA 6, CC BY 4, CC BY-NC-ND 3, CC0 2 | Only CC0, CC BY, CC BY-SA (and CC BY-ND, shown unchanged). 52 of those 60 animals have at least one such photo. Set `MediaLicensePolicy.allowsNonCommercial = false` |
| iNaturalist observation sounds | animal detail recordings and offline downloads | Each recording is checked for a Creative Commons licence. The iNaturalist credit and link to the source observation are shown. Audio is kept unchanged. | Set `MediaLicensePolicy.allowsNonCommercial = false` to exclude CC BY-NC variants. |

`MediaLicensePolicy` (in `TaxonMediaService.swift`) already skips photos without a licence and
picks the first allowed photo as the animal's main photo. Details saved before this change
keep their old photo until the offline data is cleared in Settings or downloaded again.

The 40 app icons are AI-generated illustrations. All 40 follow the user-supplied frog illustration in `Tools/AppIcons/style-reference.jpg`. No iNaturalist photos are used for app icons. Original square artwork is stored in `Tools/AppIcons/Artwork`; `export.py` only scales the complete artwork to the asset sizes, without cropping or rounding.

## Open points

**To check by hand before the App Store release** (the maintainer will do these):

- **iNaturalist API.** Accepted: iNaturalist's code is open source and its data exports
  are openly licensed, so the app keeps using the API. Photos and recordings each keep their own licence, which `MediaLicensePolicy` checks. Their terms forbid
  using iNaturalist data to train commercial AI models; the app does not do that.
- **Code licence.** The repository has no `LICENSE` file yet, so the code is not open source
  in the legal sense. MIT or Apache-2.0 work with the App Store; GPL is awkward there.

## Checked and not used

| Source | Why not |
|---|---|
| Animal Diversity Web | CC BY-NC-SA: non-commercial and share-alike. It is the main source of mating system and locomotion records in EOL |
| IUCN Red List data and API (habitats, threats, population trend) | Non-commercial terms; commercial use needs a licence from IUCN. The Red List *category* comes from Wikidata (CC0) instead |
| EOL trait export (`traits_all.zip`, Zenodo 13305577) | No overall licence ("not specified"); each record inherits its source's terms. Mostly country lists and datasets used here already |
| Tobias et al. 2016, territoriality and social bonds of 10,328 bird species | CC BY 4.0 and a good fit ("how it lives" for birds), but the supplementary spreadsheet could not be downloaded automatically. Download `DataSheet2.xlsx` from the article's Supplementary Material tab (doi 10.3389/fevo.2016.00074) into `DataPipeline/.cache/traits/` to add it |


## Credits shown in the app

CC BY sources need credit: *Settings → Data Sources* and *Animal Characteristics* list every
source with a link, the animal page names the sources of its characteristics, the photo shows
its photographer and licence, each recording credits its author and links to the source observation, and the Wikipedia reader shows the CC BY-SA notice and a link to
the article.
