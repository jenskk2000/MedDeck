<div align="center">

# MedDeck

**Spaced repetition til medicinstuderende. Det bedste fra Anki, uden opsætningen.**

En dansk Mac-app, der åbner dine Anki-dæk (også AnKing), planlægger dem med FSRS
og har de add-ons og studievaner, medicinstuderende bruger, bygget direkte ind.
Lavet i Aarhus: appen kender medicinuddannelsen på Aarhus Universitet.

[**Download til macOS**](https://github.com/jenskk2000/MedDeck/releases/latest) · macOS 14 Sonoma eller nyere · Apple silicon og Intel

<img src="docs/screenshots/today.jpg" width="760" alt="MedDecks I dag-skærm med dagens gentagelser, tidsbudget og gentagelseskort">

</div>

## Hvorfor MedDeck

Anki er genialt, men medicinstuderende ender med at bruge timer på indstillinger, add-ons og på at indhente efterslæb.
MedDeck beholder det, der virker (FSRS, cloze-kort, billedokklusion, delte dæk), og gør de velkendte gode
studievaner til standard i stedet for noget, du selv skal sætte op.

| Du vil… | I MedDeck |
|---|---|
| Bruge AnKing eller holdets dæk | Importér enhver `.apkg`. Noter, skabeloner, billeder, tags og fremskridt kommer med. |
| Kun læse det, du er blevet undervist i | Færdige dæk kommer **suspenderet**. Lås kort op via tag, dæk eller direkte fra en forelæsning. |
| Ikke drukne i gentagelser | Et **tidsbudget** begrænser nye kort, så gentagelserne kan nås på de minutter, du har. |
| Komme tilbage efter en uges pause | **Indhentningstilstand** sætter nye kort på pause og viser en plan for, hvornår du er igennem. |
| Få styr på kort, du bliver ved med at glemme | **Igle-indbakken** samler dem, så du kan omskrive, dele eller parkere dem. |
| Læse til eksamen | **Eksamenstilstand** hæver hukommelsesmålet for eksamenens kort to uger før og planlægger aldrig forbi eksamensdagen. |
| Opdatere AnKing til en ny version | **Sikker opdatering** viser ændringerne først og bevarer dine noter, rettelser, tags, suspenderinger og historik. |
| Lære af spørgsmålsbanker | Indsæt id'erne på **missede spørgsmål** for at låse de tilhørende kort op og tagge dem. |
| Lære fra forelæsninger | Læs forelæsnings-PDF'er, markér, tag noter pr. slide og lav kort med ét klik. |
| Se din stabilitet | Indbygget **gentagelseskort** (heatmap), stime, reel hukommelse og beherskelse pr. tag. |
| Få hjælp af AI | En indbygget **MCP-server**, så Claude og andre agenter kan søge i, tilføje og rette kort. |

## Funktioner

### Læsning
- **FSRS-6**, den algoritme moderne Anki bruger, skrevet direkte i Swift.
- **To knapper** (Igen / Godt) som standard, hvilket FSRS fungerer bedst med. Svær og Let kan slås til i Indstillinger, og MedDeck siger til, hvis Svær bruges i stedet for Igen.
- **Én I dag-skærm.** Alt, der skal gentages på tværs af dæk: gentagelser først, så nye kort.
- **Minimumsdag.** Kun dagens gentagelser, ingen nye kort, og den tæller stadig med i din stime.
- **Søskendekort udskydes.** Cloze-kort fra samme note giver ikke hinanden svaret samme dag.
- **Ret under gentagelse** (`E`), suspendér (`@`), fortryd (`⌘Z`).
- **Tempofokus.** Vis eventuelt svaret automatisk efter 10 til 30 sekunder.

<img src="docs/screenshots/study.jpg" width="640" alt="Et cloze-kort under gentagelse med knapperne Igen og Godt">

### Eksamener (eksamenstilstand)
- **Planlæg dine eksamener** med dato, prøveform (skriftlig, MCQ, mundtlig, OSCE, praktisk, opgave) og de tags eller dæk, de dækker.
- **Eksamenstilstand** starter 14 dage før (kan ændres). Eksamenens kort sigter efter en højere hukommelse (92–94 % afhængigt af prøveformen), og hver gentagelse halverer tiden til eksamen, så kortene kommer igen et par gange i stedet for at hobe sig op den sidste aften. Efter eksamen kører alt som normalt igen.
- **Parathed**: forventet hukommelse på eksamensmorgenen, og hvor mange kort der endnu ikke er set eller stadig er suspenderet, med oplåsning i ét klik.
- **Aarhus Universitet er bygget ind**: vælg dit semester (bachelor 1–6, kandidat 1–6), og MedDeck tilføjer hvert kursus som en eksamen med et tag som `AU::B2::Funktionel_anatomi_og_histologi` og et dæk, hvis du vil have det.
- Et studietip til hver prøveform på eksamenskortet.

### Delte dæk uden at miste dit arbejde
- **Sikker opdatering** af et færdigt dæk (fx en ny AnKing-version): vælg *Ny version af et dæk jeg allerede har*, når du importerer. Du ser, hvad der ændres, før noget bliver gemt. Dækkets indhold opdateres, og nye noter og kort tilføjes (suspenderet), men personlige felter (Personal Notes, Lecture Notes, Missed Questions …), noter du selv har rettet, dine egne tags, suspenderede kort, flag og gentagelseshistorik bliver aldrig rørt. Der gemmes et øjebliksbillede først.
- **Missede spørgsmål** (⇧⌘M): indsæt id'erne på de spørgsmål, du svarede forkert på i UWorld, AMBOSS eller en anden spørgsmålsbank. Kort med de id'er som tag låses op og tagges `#missed::<dato>`.
- **Langsomme kort**: et kort, der tager over 20 sekunder ved hver af de sidste tre gentagelser, havner i igle-indbakken, fordi det sandsynligvis spørger om for meget på én gang.

### Gode vaner, bygget ind
- **Forelæsningssynk.** Knyt en forelæsning til et tag, og lås præcis de kort op, når du har haft forelæsningen.
- **Tidsbudget.** Angiv hvor mange minutter om dagen du kan læse (standard 60). Nye kort begrænses, så gentagelserne kan nås, og I dag-skærmen fortæller hvorfor.
- **Indhentningstilstand.** Slår til, når forsinkede gentagelser overstiger to normale dages arbejde. Nye kort sættes på pause, og de forsinkede kort, du sandsynligvis stadig husker, kommer først, så hvert minut rydder mest muligt.
- **Igle-indbakke.** Kort glemt 8+ gange havner i en indbakke i stedet for at blive suspenderet i det stille: omskriv, behold eller suspendér.
- **Tips til gode kort.** Mens du skriver et kort, advarer MedDeck om lange svar, lister i cloze, manglende kontekst og dubletter (minimumsinformationsprincippet).
- **Øjebliksbilleder** før hver import eller større oplåsning, gemt i 30 dage.

### Forelæsnings-PDF'er
- Åbn en forelæsnings-PDF, **markér** tekst og hav **noter til hvert slide**.
- **Lav et kort fra en markering**: cloze, spørgsmål/svar eller **billedokklusion af hele slidet**.
- Hvert kort lavet fra et slide linker tilbage til det, så du kan hoppe til kilden fra svarsiden.

### Linkkort og åbne filer (idéer fra Obsidian)
- **Linkkort** (⌘G): hvert kort er en prik, forbundet med sine tags, den forelæsning det kom fra, og de kort, du har linket det til. Prikkerne er farvet efter, hvor godt du kan kortet lige nu (rød = svag, grøn = stærk), så svage klynger springer i øjnene. Klik på et tag eller en forelæsning for at se kortene, svageste først, og læse dem. Klik på et kort for at se dets links. Vælg et dæk eller tag, gruppér efter bredere tag-niveauer, træk, knib eller scroll for at zoome.
- **Links og tilbagelinks**: link relaterede kort (fx et lægemiddel til den fysiologi, det virker på). Hvert kort viser sine links, de kort der linker til det, og andre kort fra samme slide, plus en knap der åbner forelæsningens PDF på det slide.
- **Dine kort som almindelige filer** (⇧⌘E): eksportér kort og forelæsninger som Markdown med YAML-front matter (dæk, tags, beherskelse, kilde-slide). Mappen kan åbnes som en Obsidian-vault, hvor tags, `[[links]]` og slide-noter også virker.

### Billedokklusion
- Træk bokse hen over et billede eller slide; hver boks bliver sit eget kort ("skjul alle, gæt én").
- Giv boksene en etiket, så svarsiden navngiver strukturen.

### Statistik
- **Gentagelseskort** for det seneste år, stime, **reel hukommelse** (i dag, 7 dage, 30 dage, år) i forhold til dit mål, og **beherskelse pr. tag** (anslået hukommelse lige nu).

<img src="docs/screenshots/stats.jpg" width="640" alt="Statistik med gentagelseskort, reel hukommelse og beherskelse pr. tag">

<sub>Skærmbillederne bruger et demobibliotek med eksempelkort.</sub>

## Installation

1. Hent `MedDeck-x.y.z-macOS.zip` under [Releases](https://github.com/jenskk2000/MedDeck/releases/latest) og pak den ud.
2. Træk **MedDeck.app** over i Programmer.
3. Appen er ikke notariseret endnu, så første gang skal du højreklikke på den og vælge **Åbn**. Eller kør:
   ```bash
   xattr -dr com.apple.quarantine /Applications/MedDeck.app
   ```

Dæk gemt af nyere Anki-versioner er komprimeret med zstd. Hvis en import beder om det, så installér det én gang med `brew install zstd`.

## Kom i gang

1. **Importér dine dæk**: `⌘I`, vælg en `.apkg`, og angiv om det er et færdigt dæk (importeres suspenderet), dine egne kort (klar til at læse) eller en ny version af et dæk, du allerede har. Din Anki-samling bliver aldrig rørt; MedDeck har sit eget bibliotek i `~/Library/Application Support/MedDeck`.
2. **Opsæt dit semester**: gå til **Eksamener** → **Opsæt mit AU-semester…** og indtast eksamensdatoer og prøveformer fra din eksamensplan.
3. **Lås op, hvad du er blevet undervist i**: vælg et tag i sidepanelet og tryk **Lås op**, eller knyt en forelæsning til et tag.
4. **Læs**: tryk **Læs nu** på I dag-skærmen. `Mellemrum` viser svaret og giver Godt, `1` er Igen.
5. **Justér to indstillinger**, hvis du vil (`⌘,`): dine daglige minutter og dit hukommelsesmål (90 % er et godt udgangspunkt).

### Tastaturgenveje

| Tast | Handling |
|---|---|
| `Mellemrum` | Vis svar / Godt |
| `1` `2` `3` `4` | Igen / Svær / Godt / Let |
| `E` | Rediger note |
| `⌘Z` | Fortryd sidste svar |
| `@` | Suspendér kort |
| `Esc` | Forlad runden |
| `⌘N` | Nyt kort |
| `⌘I` | Importér Anki-dæk |
| `⌘O` | Åbn forelæsnings-PDF |
| `⇧⌘O` | Ny billedokklusion |
| `⌘G` | Linkkort |
| `⇧⌘E` | Eksportér som Markdown |
| `⇧⌘M` | Missede spørgsmål |

## Til AI-agenter

MedDeck er lavet, så AI-agenter nemt kan arbejde med den. Det samme program er både app, kommandolinjeværktøj og MCP-server.

### MCP (Claude Desktop, Claude Code, Cursor, …)

```bash
claude mcp add meddeck -- /Applications/MedDeck.app/Contents/MacOS/MedDeck mcp
```

Eller i en JSON-konfiguration:

```json
{
  "mcpServers": {
    "meddeck": {
      "command": "/Applications/MedDeck.app/Contents/MacOS/MedDeck",
      "args": ["mcp"]
    }
  }
}
```

### Værktøjer

| Værktøj | Hvad det gør |
|---|---|
| `study_overview` | Dagens gentagelser, tilladte nye kort, tidsbudget, efterslæb, stime, reel hukommelse og aktive eksamener |
| `list_decks` | Dæk med antal gentagelser og nye kort |
| `list_tags` | Tags, evt. filtreret på præfiks |
| `search_notes` | Søg i tekst; filtrene `tag:Navn` og `deck:Navn` |
| `get_note` | En notes felter og tags |
| `add_note` | Tilføj et basis- eller cloze-kort med tags, dæk og kilde |
| `update_note` | Ret felter eller tags |
| `unlock_cards` | Lås kort op for et tag eller dæk (prøvekørsel som standard) |
| `leeches` | Kort i igle-indbakken (ofte glemt eller langsomme) |
| `list_exams` | Eksamener med parathed, og om eksamenstilstand er slået til |
| `add_exam` | Planlæg en eksamen; `au_course` udfylder et kursus fra Aarhus Universitet |
| `au_curriculum` | AU-medicins semestre og kurser med foreslåede tags |
| `missed_questions` | Lås op og tag kort for missede spørgsmåls-id'er (prøvekørsel som standard) |
| `update_apkg` | Sikker opdatering af et delt dæk; returnerer ændringerne (prøvekørsel som standard) |
| `import_apkg` | Importér en `.apkg` fra en sti |
| `link_notes` | Link to relaterede noter (eller fjern linket) |
| `note_links` | En notes links, tilbagelinks, kilde-slide og kort fra samme slide |
| `links_map` | Linkkortet som data: noter, tag- og forelæsningsknuder med beherskelse, og kanter |
| `export_markdown` | Eksportér noter og forelæsninger som Markdown-filer til en mappe |

Værktøjernes beskrivelser er på engelsk, da det er dem, agenterne læser.

### Kommandolinje

```bash
MEDDECK=/Applications/MedDeck.app/Contents/MacOS/MedDeck
$MEDDECK tools                                    # vis værktøjer
$MEDDECK tool study_overview                      # JSON ud
$MEDDECK tool add_note '{"type":"cloze","text":"{{c1::Adrenalin}} 0,5 mg i.m. er førstevalg ved anafylaksi","tags":["Akut"]}'
$MEDDECK import ~/Downloads/AnKing.apkg --premade
$MEDDECK tool add_exam '{"au_course":"Medicinsk fysiologi","date":"2027-01-18","format":"written"}'
$MEDDECK tool update_apkg '{"path":"~/Downloads/AnKing_v13.apkg"}'   # viser ændringerne; tilføj "dry_run":false for at opdatere
```

Tilføj `--library <mappe>` til en kommando for at bruge et andet bibliotek.

Alt gemmes i en almindelig SQLite-database i `~/Library/Application Support/MedDeck/library.sqlite`, så scripts også kan læse den direkte.

## Byg selv

Kræver Xcode 16 eller nyere (Swift 5.10+).

```bash
git clone https://github.com/jenskk2000/MedDeck.git
cd MedDeck
swift test                 # tests
swift run MedDeck          # kør appen
./scripts/build-app.sh     # byg dist/MedDeck.app og en zip
./scripts/make-strings.py  # generér de danske tekster og vis tekster uden oversættelse
```

Appen er kun på dansk. Teksterne skrives på engelsk i koden og oversættes i `scripts/da.py`. Skriv brugerfladetekst som strenge direkte i `Text`, `Button`, `Label` osv. (eller `String(localized:)`), så den kan oversættes.

Koden er delt i `MedDeckCore` (planlægning, import, lagring, visning, agent-API; ingen brugerflade) og `MedDeck` (SwiftUI-appen).

## Køreplan

- Prøveformer og eksamensdatoer pr. AU-kursus hentet fra kursuskataloget
- Danske færdige dæk: et startdæk pr. AU-semester
- FSRS-parametre optimeret ud fra din egen historik
- Synkronisering mellem enheder og en iPhone-app

Idéer og fejlrapporter er velkomne under [Issues](https://github.com/jenskk2000/MedDeck/issues).

## Tak til

- Planlægningen følger den åbne [FSRS-algoritme](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm) fra Open Spaced Repetition-projektet.
- Kan bruge dæk lavet i [Anki](https://apps.ankiweb.net). MedDeck er et selvstændigt projekt og har ingen tilknytning til Anki, AnkiWeb eller AnKing.

## Licens

MIT. Se [LICENSE](LICENSE).
