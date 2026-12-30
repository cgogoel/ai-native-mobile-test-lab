# Attack paths

An attack path is a way from an outside position (someone on the network, another app) to something worth
having, through several weaknesses. A path is only real if every weakness on it is real **and** each one
leads to the next. The Mac app's Attack Paths page tests both, and shows which paths hold.

## Use it

1. Open **Attack Paths** and import a result (`.json`), which holds everything in one file. Or import a report
   (`.md`), with its triage page (`.html`) if there is one: the page tells the tests which hosts and code each weakness is about. **Show an Example** loads an invented one.
2. Choose a path, then **Test This Path**. That turns on its testable pieces on the New Test page.
   To see code that arrives as an update, turn on "Clear the app's data first".
3. Already tested this app? **Use a Past Test** checks the pieces that only need a recording against one the
   box still has, without using the phone.
4. Run the test, then go back. The page uses the results of every test you've run of that report.

## Have a model write them

**Generate…** makes a report from scan files, an app file (`.apk`, `.ipa` or a split package), or both.

1. Add the files. Give it everything a scanner made for the app, in as many files as it comes in. Each is recognized
   by what's in it, not by its name:

   | File | What the model gets |
   |---|---|
   | SARIF, MobSF JSON, or a JSON or CSV list of issues | Every kind of issue, with some of its places and code. For MobSF also exposed parts, links, permissions, addresses and functions used |
   | HAR | Hosts, paths and result codes. Never headers, contents, or what follows a question mark |
   | PCAP or PCAPNG | Who was contacted, on which port, and whether what was sent was encrypted. Never what was sent |
   | CycloneDX or SPDX | The software in the app, and known flaws if it lists them |
   | Other tables (CSV), such as permissions or domains | The rows |
   | Anything else that's text | Its beginning, and a request to work out what it is |

   Together they're cut to about 120,000 characters. Short files leave their room to long ones.
2. Choose a skill, type what to look for, or both. Skills are kept on the Skills page.
3. Choose a model, and press **Generate**. The result opens like any other report, and every path starts untested.

An app file goes to the box, which only reads it. For Android the model can look at any class's code, as Android's
own instructions, and search it. For an iPhone app it sees settings, names and text, but not the code, so add a scan file if you have one.

The model fills in a fixed shape and Test Lab draws the graph, so any skill works, whatever format it was written for.
Evidence is looked up in what the model was given. Weaknesses whose evidence isn't there are named in the notes: check
those first, because models make things up. **Save a Copy to Downloads** gives you the report's files.

What the model reads goes to that model. With Claude that's Anthropic; with a local model it stays on your machines.

## What the graph shows

| | Meaning |
|---|---|
| Thick red line | A valid path: every weakness and hand-off on it was validated |
| Thick line in other colours | No path is valid yet. This is the one closest to it, coloured by what's been shown |
| Box | A weakness, with its hand-offs. It's validated only when all of them are |
| Green, crossed shield | Tested, and it didn't hold. Paths through it are blocked |
| Dashed | Not tested, or the test couldn't tell |
| Attacker positions | Assumed. Nothing tests whether someone can get there |

A path can have several ways through. The best one is highlighted; choose another at the top.

The newest test that settled a piece counts. One that couldn't tell doesn't undo it. What the report itself
says ("Confirmed", "Theoretical") is shown under Details, and never counts as a result.

Under **Details** you can change which check a piece gets, move a hand-off to another weakness, or decide
a piece yourself, for example after reading the code. Those are marked "Decided by you".

## Change replies and craft input

Some hand-offs only show when something is wrong on purpose. Turn on **Change replies and craft input** for the
test (Test This Path does it when a piece needs it). Use it only on apps you're allowed to test. The kinds are
fixed on the box; the model works out from the finding which to use, where, and with what.

| What | How | Shows |
|---|---|---|
| Changed download | Code the app downloaded in an earlier test is served with other bytes and **the same code**, with the new hash in the reply that names it. The app is restarted, and the box reads what it runs | The app doesn't check who made the code |
| Changed script | The same for a .js file an app fetches for itself: a comment is added at its end. On an iPhone the lab can only see whether the app then reports the new version | The app doesn't check who made the script |
| Changed value or message | One value in a JSON reply, or text in a readable raw message, becomes a marker | The app trusts that reply |
| Test page | A page the box answers for itself lists the app functions it can see, and calls none | Pages from elsewhere reach native code |
| Test document | The probe app hands over an HTML, SVG, text, Excel or Word file with a small script that reports that it ran | A viewer runs script from a document |
| Decoy file | A marker file in the app's private storage (rooted phone), removed when the capture stops | Crafted input can read private files, without reading a real one |

Requests to servers are never changed, and nothing goes to an address the lab doesn't answer for. Every change
is noted in `altered.jsonl`, and the run is marked, because the app isn't behaving normally in it.

## Limits

Nothing here carries working attack code: markers show that a flaw is there, not everything it could do. A file
that's signed inside, or isn't an archive or a script, can't be changed without also changing its code, so that comes out
"partial" or isn't tried. A refused change can look the same as one that wasn't used yet.

## The report

Markdown, with these parts. Only the graph is required.

- `# <App> attack paths`, and somewhere ``Package `com.example.app`, version 1.0``
- A Mermaid `flowchart` of all paths. Classes `entry`, `stage` and `goal` say what each box is. Weaknesses
  are named `#<number> <name>`, and the number is the finding's place in the triage page.
- **Chain ranking**, a table with `Chain` (`C1 Name`), `Links` (`#1, #4`), `Impact` and `Status`
- **Chain details**, a `### C1 <objective>` heading for each, with `- **Prerequisites.** ...` lines
- **Relationship matrix**, a table with `Issue` and `Gives attacker`
- **Validation plan**, a table with `Chain`, `Transition`, `Condition to verify`, `Evidence source`,
  `Possible if`, `Control holds if` and `Status`. Each row is one hand-off.

The triage page is HTML whose script holds `const F = [ ... ];`, a JSON list of findings with `v`, `rule`,
`loc`, `what`, `verdict` and `evidence`.

`mac-app/Sources/LabKit/PathExample.swift` has a complete example.

### As one JSON file

The same things under these names. Others are ignored.

| | |
|---|---|
| `app` | `name`, `package` or `bundle_id`, `version` |
| `findings` | For each: `id`, `rank`, `title`, `component`, `root_cause`, `evidence`, `severity`, `validation_status`, `gives` |
| `graph.nodes` | `id`, `kind` (`attacker`, `finding` or `objective`), `label`, `zone`, and for a weakness `finding` and `rank` |
| `graph.edges` | `from`, `to`, `relationship`, and `chains`: the paths this arrow belongs to |
| `chains` | `id`, `rank`, `short`, `objective_node`, `links` (finding ids), `impact_level`, `feasibility`, `status`, `prerequisites` |
| `validation_plan` | `chain`, `transition` (`#1 to #4`, by rank), `condition`, `evidence_source`, `possible_if`, `control_holds_if`, `status` |

A finding that no chain uses isn't shown. If one is a way in by itself, give it a chain with that one link.

## Something to try it on

[reference-apps](../reference-apps/README.md) has an Android and an iPhone app made for this, with routes that work and routes that don't.

## Exporting

**Export Report** on the Attack Paths page saves a folder in Downloads with four files that say the same:

| File | For |
|---|---|
| `.json` | Importing again, on this Mac or another, with every path, check and test result. Other tools can read it too: it follows [the layout above](#as-one-json-file), with a `result` for each part |
| `.html` | Reading and sharing. It opens in any browser and needs nothing else. Test Lab can import it like the JSON |
| `.md` | GitHub, wikis and editors. The graph is in it as Mermaid, and as a link to the picture |
| `.svg` | Slides and documents. The graph as a picture that stays sharp at any size |

They hold the results as they are at that moment. Imported results are marked as imported, and the recordings behind them
aren't included. Tests you run on this Mac, and what you decide yourself, count before them. The Markdown alone brings back
the paths without results. The files hold what the report says about the app, so share them as you would the report.
