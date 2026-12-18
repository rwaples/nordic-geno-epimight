# Self-test data

## The toy site

`toy/` is a small simulated site in the kit's input formats. It is not real data.
`toy/site.yaml` is its site file, `toy/plan/` its plan and `toy/data/` its data.

- `data/pedigree.tsv`: 7,500 people in five generations of 1,500, with `id, mother, father,
  sex, birth_date`, and the four people of the table-end case below. The first two
  generations are founders' lines with no trait rows.
- `data/trait1.tsv`, `data/trait2.tsv`: one row for each of the 4,500 people in generations
  2 to 4 and the two siblings of the table-end case, with
  `id, trait, status, status_date, code`. Status 2 (a competing event) occurs in both.
- `plan/`: h² for both traits and rg in both
  directions, for PO, FS and HS, stratified by birth year in 25-year bins (1900, 1925,
  1950).

simACE simulated the pedigree and both traits (seed 20261008; 1,500 people per
generation; follow-up ending at age 80, 75 and 65 in generations 2, 3 and 4).
fitACE_epimight's `create_input` built the first kit's pool from it, and 803 censored
outcomes became competing events. `build/make_toy.R` rebuilt that toy in these formats
without changing any outcome: it draws birth dates per generation, 25 years apart, so
every date falls before `study_end`, and sets each `status_date` a fraction of a year past
the first toy's age, so the cohort table's whole-year ages equal the first toy's. Each case
gets a placeholder `code`. To rebuild it:

```sh
git show python-v0:selftest/toy/pedigree.tsv > /tmp/old_pedigree.tsv
git show python-v0:selftest/toy/pool.tsv > /tmp/old_pool.tsv
pixi run Rscript kit/selftest/build/make_toy.R /tmp/old_pedigree.tsv /tmp/old_pool.tsv kit/selftest/toy/data
```

`python-v0` is a local branch, not on GitHub. It does not add the table-end case.

### The table-end case

The last rows of the three data files were added by hand: founders 7500 and 7501, with no
trait rows, and their children 7502 and 7503, born in 1952. 7502 is a trait1 case at age
68; 7503 is censored at 70 with 7502 as an affected full sibling. Everyone else born in
the 1950 bin is followed to 65, so at 70, the last age the trait1 population and FS
family-history CIFs of that bin share, the population CIF has risen (to 0.496) past the
family-history one (0.167). h² there is not above 1e-10, and EPIMIGHT reads h² only at
that age, the end of the h² table (rwaples/epimight#17): the stratum has no h² and leaves
the pool, and both FS rg analyses have no rg for 1950. Before the rule, h² stepped back
to age 58. Both siblings are trait2 censored at 70. A CIF row at a cause-1 age gives
F(age-), so the case is at 68, not 70: the population curve's last row, at 70, then holds
the jump.

## What `pixi run selftest OUT/` checks

It copies the toy into `OUT/`, turning ids into text and renaming three probands `001`,
`1` and `1.0`, and adds one analysis, `h2_unestimable`, that has no affected relative.
It runs every step in `OUT/run/` and checks:

- the h², rg, rhh and CIF estimates, their native SEs, and the h², rg and rhh sandwich SEs
  against fitACE_epimight's independent Python values in `expected/h2.tsv`,
  `expected/rg.tsv` and `expected/cif.tsv`, written by its
  `scripts/kit_selftest_expected.py` at `ef685dd` (branch `main`);
- for every trait, relationship and stratum, that the CIFs with and without relatives
  have, at their last rows, cases that add up to the population CIF's, and that the
  with-relatives CIF has the cases of the probands with `relatives_n_<relationship>` above
  0 in `OUT/run/2_cohort/relatives_n.tsv` (a stratum with no case has no row: 0);
- that `001`, `1` and `1.0` stay three people;
- that `h2_unestimable` comes out as NA rows with a note;
- that `OUT/run/6_export/` holds only the shareable files, no count from 1 to
  `export_min_count`, none that the population CIF and one CIF with or without relatives
  give as the other's, and a `run.yaml` without paths;
- that the cohort-table cases below match `expected/cohort_cases.tsv.gz`;
- that broken copies of the inputs each stop the check step with their own code.

`OUT/` must be new or empty.

## The cohort-table cases

`cohort_cases/` is a site on the toy's data in which each trait is one set of the
trait rules: follow-up windows, the relatives' window (with `relative_windows.tsv`
overrides), each `trait2` rule and action, and `filter_relatives`. Every trait is
analysed for all eight relationships. `expected/cohort_cases.tsv.gz` is its cohort table
as the collaborators' `R/make_epimight_tte.R` builds it, one call per trait and
relationship, with the same pedigree pairs:

```sh
pixi run Rscript kit/selftest/build/cohort_oracle.R R/make_epimight_tte.R kit/selftest/cohort_cases kit/selftest/expected/cohort_cases.tsv
gzip -n -9 kit/selftest/expected/cohort_cases.tsv
```

`pixi run test` checks that the kit's cohort step reproduces it row for row.

The first kit's pool differs from the toy's cohort table in one place: PO for people born
1900-1909 (3,000 rows). simACE gave their parents outcomes, but the parents are not in
the study population, and the kit counts only relatives with a trait-file row.
