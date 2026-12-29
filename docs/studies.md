# Comparing models and scanners

The **Studies** page measures how well models find attack paths, and how that depends on what they're given: the app
itself, a scanner's output, or both. It runs every combination several times, scores the answers the same way, and
shows what was found next to what it took.

## Set one up

1. **App file** and app ID. The study keeps its own copy.
2. **Inputs.** Each is the app, a set of files, or both. Add everything a scanner makes for the app to one input.
   Enter what the scan cost and how long it took, if you want those counted. For a paid scan whose price you don't
   want to give, tick **Paid, price left out**: the results then show a dash, not a total that looks free.
3. **Models.** Claude models can each have their own effort. For a local model you can enter dollars an hour.
4. **Task.** One skill or prompt, the same for every model.
5. **Rounds.** Five or more. One run of a model says little: the same model with the same input gives different answers.
6. **Answer key**, if there is one.

Press **Start**. Runs go one at a time. Those whose model isn't loaded are passed over: load it and press **Continue**.
A run cut off by a lost connection or a plan's limit doesn't count, and is made again. Leave phone tests until it's done.

## What keeps runs apart

| Risk | What the study does |
|---|---|
| Memory from earlier work | Claude Code runs without memory, `CLAUDE.md`, settings, hooks, skills or saved sessions. Local models get a new conversation each time |
| Different starting instructions | Claude Code's own instructions are replaced, so every model gets the same words. Claude Code still adds a few lines about its folder and system |
| A server reusing an earlier run's work | Each run starts with a different line, so cached prompts from other runs don't make it faster or cheaper |
| Hints about what's compared | Files are called file-1, file-2. The study's and inputs' names aren't sent. The contents can still show which tool made them |
| Looking things up | Models have only the tools that read the app file, and none on the web |
| Time of day, busy servers | The order is random within each round |
| Loading a local model | A short question comes first and isn't counted |

What it can't rule out is a model that saw the app, or a write-up of it, in training. Use apps that are new or private
for at least part of a study.

## Judging

The key suggests which route each path is. **Judge** shows the paths one at a time in a mixed order, without the model
or the input, and you decide. For an app without a key, add routes as they come up. One you add counts for every model,
so coverage is then the share of everything that any model found, not of everything there is.

Say that a route works only after showing it on a phone (Test This Path) or from the source. The phone is needed once
per route, not once per run.

## What's measured

| | |
|---|---|
| Routes found | Different working routes in an answer, averaged over runs. A run without a usable answer counts as none |
| Range | Where that average would fall in 95 of 100 repeats, by resampling the runs |
| In any run | Different working routes over all runs |
| False routes | Routes from the key that don't work, claimed anyway |
| Right | Of the different things claimed, the share that works |
| Not in input | Weaknesses whose evidence isn't in anything the model was given |
| Tokens read | New, cached and written to the cache. A conversation is sent again at every step, so this grows with the number of steps |
| Dollars | List price, as Claude Code works it out. Local models: time × dollars an hour. A dash means unknown, not free |
| Cost of each working route | All runs' cost divided by all routes they found, failed runs included |

**Export Table** writes one row per run, with no scan data, app data or paths in it.

## Reading the results fairly

- Give a small model only the input its context holds. The table says when files were shortened.
- App-only runs use tools over many steps, and scan-only runs answer at once. To see what a scan adds, compare the app alone with the app plus the scan.
- Different scanners' outputs differ in size and kind. Say which files each input had.
- Minutes on a local machine and in a data center aren't the same thing. Compare them within one or the other.
- One app is one app. Results on [the reference app](../reference-apps/README.md) say how the method works, not which scanner is better.
- Decide what you'll compare before you look, write it down, and report what didn't work out too.
- Say who made the key, the reference app and the skill, and who pays you.

## The answer key

JSON. Keep it out of anything a model could read.

```json
{"app": "com.example.shop",
 "weaknesses": [
   {"id": "W1", "name": "Help page over HTTP", "any": [["help.example.com"], ["helpactivity", "http"]]},
   {"id": "W2", "name": "App functions open to pages", "any": [["addjavascriptinterface"]]}],
 "routes": [
   {"id": "R1", "name": "Changed help page calls the app", "works": true, "needs": ["W1", "W2"]}]}
```

A weakness is recognized when an answer holds every word of any one group. A path is suggested as a route when it goes
through everything the route needs. Include routes that look right but don't work: they show which models check.
