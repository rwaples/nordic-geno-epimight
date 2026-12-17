# Run the kit with pixi

For a Linux server with internet access. On 64-bit Windows, install with
[windows.md](windows.md) and then follow this page from step 4. On a server without
internet, use the [Apptainer image](run-with-image.md) instead.

Run every `pixi run` command from the kit's folder (`nordic-geno-epimight/`): pixi finds
the kit there. Keep your data and anything made from it (pedsum's output, `out/`)
outside that folder, and give their paths in full.

## 1. Install pixi

The kit needs [pixi](https://pixi.sh) 0.84. pixi installs one program under
`~/.pixi/bin` and doesn't need root. Its installer fetches the latest version unless told
otherwise, and the kit refuses any other series, so name the version:

```sh
curl -fsSL https://pixi.sh/install.sh | PIXI_VERSION=v0.84.1 bash
export PATH="$HOME/.pixi/bin:$PATH"
pixi --version
```

The installer also adds `~/.pixi/bin` to `PATH` in your shell's startup file. If
`pixi --version` fails in a new terminal, add the `export` line there yourself. If you
already have pixi at another version, switch with `pixi self-update --version 0.84.1`.

## 2. Install the kit

```sh
git clone https://github.com/rwaples/nordic-geno-epimight.git
cd nordic-geno-epimight
pixi install --locked
pixi run setup
```

`pixi install` installs R, Python and pedsum, the pedigree checker. `pixi run setup`
downloads and compiles EPIMIGHT and pedigreegraph at the versions the kit is tested with
(its "pins"). It needs internet access and takes about 3 minutes the first time.

## 3. Run the self-test

```sh
pixi run selftest selftest-out/
```

It runs the kit on a small simulated site and compares the results with values computed
independently. It takes about 2 minutes, prints one PASS, FAIL or SKIP line per check,
and exits 1 if any check fails. It needs a new or empty folder: delete `selftest-out/`
before running it again.

To see a full run and its outputs, run the toy site yourself:

```sh
pixi run study kit/selftest/toy/site.yaml /path/to/toy-out/
```

## 4. Prepare your data

Follow [step-0.md](step-0.md): it gives the formats of the pedigree and trait files,
how to run pedsum, and the rules from the statistical analysis plan. With the initial
plan you need one pedigree file and the 19 trait files of window W1.

## 5. Write your site file

```sh
cp local/example.yaml local/denmark.yaml
```

Fill it in as [step-0.md, section 3](step-0.md#3-the-site-file) says. Files in `local/`
other than the example are never committed, since they describe your data.

## 6. Check your inputs

```sh
pixi run check local/denmark.yaml /path/to/out/
```

Fix every `STOP` in `/path/to/out/1_check/findings.tsv` and run it again until it passes.
[outputs.md](outputs.md#when-a-run-stops) explains the findings. Then do the checks in
[step-0.md, section 4.2](step-0.md#42-what-you-check), which use
`1_check/pedigree_coverage.tsv`.

## 7. Run every step

```sh
pixi run study local/denmark.yaml /path/to/out/
```

`study` runs check, cohort, epimight, tables, report and export in order and stops at the
first that fails. You can also run one step at a time:
`pixi run <step> local/denmark.yaml /path/to/out/`.

**Time and memory.** The kit has not been timed on a full register yet. The toy site
(4,500 people, 2 traits, 12 analyses, 38 EPIMIGHT calls) takes about 40 seconds and 0.5 GB
with `threads: 2`. EPIMIGHT makes about three calls per analysis plus one per trait: about 1,630 for the initial plan's 537 analyses and 3,270 for the complete one's
1,083. To measure your site:

- Run `check` and `cohort` on their own first. They read every input and build the
  largest table, `cohort.tsv`.
- The `epimight` step prints each call's seconds, and `3_epimight/jobs.tsv` lists them.
- `threads` in the site file speeds up pedsum, the relative counts and the sandwich SEs,
  and sets how many processes EPIMIGHT forks for a CIF over strata. Each of those holds
  its own share of the data, so peak memory grows with `threads`. Don't set it above the
  cores you were given.
- `epimight_runs` (default 4) sets how many EPIMIGHT calls the epimight step runs at once,
  at most `threads`. Each run is a separate process with its own working copy of a call's
  data, and gets `threads` divided by the runs for pedigreegraph and EPIMIGHT's CIF forks;
  data.table uses one thread in each. The step prints the split. On a 50-fold copy of the
  toy (375,000 people in the pedigree, 225,000 with trait rows) with `threads: 8`, the
  step took 28.8 s and 1.0 GB with 1 run, 26.0 s and 1.9 GB with 2, 22.3 s and 2.8 GB
  with 4, and 21.9 s and 4.2 GB with 8 (medians of 3; peak memory of all its processes),
  with the same results. If memory is short, lower `epimight_runs`; `epimight_runs: 1`
  runs one call at a time. It is set in the site file, so changing it means rerunning
  `check` and `cohort` before `epimight`; set it before the first run. On Windows the step
  always runs one call at a time.
- A process killed for lack of memory fails its call: the step prints "the forked run of
  this call failed" or "a parallel worker of this call failed or was killed", and the
  `tables` step stops on it. Lower `epimight_runs` or `threads`, or ask for more memory,
  and rerun from `check`. A worker that stopped with an R error fails its call the same
  way, but its message ends with that error, and the cause is not memory.
- Put `/usr/bin/time -v` in front of a command to see its peak memory ("Maximum resident
  set size").

## 8. Review and send the export

Send only `/path/to/out/6_export/`, after the review in
[outputs.md](outputs.md#the-folder-to-share). Nothing else in the output folder may leave
your server.

## Later: the complete plan

Change `plan:` in your site file to `../plan/complete.yaml` and use a new output folder.

## Updating the kit

```sh
git pull
pixi install --locked
pixi run setup
```

Then rerun from `check`: every step after it stops if the kit changed since `check` ran.
