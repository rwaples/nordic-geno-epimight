# Relatives are counted by pedigree role, not birth order

Status: accepted for now (2026-10-14); to revisit with collaborators against birth order

## Context

The kit builds EPIMIGHT's input, the cohort table, so it decides who counts as a person's parent, aunt or
grandparent. EPIMIGHT's own SQL for the iPSYCH registry keeps, for vertical kinds, every
relative of that kind born before the person (`inst/extdata/sql/partials/relatives-counting.sql:57-58`
at `55803e1`), in either direction. That drops an uncle younger than his nephew and
admits an older nephew as if he were an uncle.

## Decision

Vertical relationships count by pedigree role: `PO` a person's parents, `Av` their aunts
and uncles, `1G` their grandparents, from pedigreegraph's directional pair codes (MO and
FO, Av, GP), whatever the birth dates. Sibling and cousin relationships are symmetric.

## Consequences

- Counts for `PO`, `Av` and `1G` can differ from those of iPSYCH's SQL and of
  make_epimight_tte with `vertical = "older"`, so their h² is not directly comparable.
- No relationship counts a person's children or nieces and nephews.

## Amendment (2026-12-18): half sibs need both parents known

pedigreegraph calls two people MHS when they share a known mother but not both parents,
and PHS likewise through the father
(`crates/core/src/relationships/sibling_index.rs:163-181` at pedigreegraph v0.16.0). So two
children of one mother are MHS whenever either father is unknown, and some of these pairs
may be full sibs, whose relatedness is 0.5, not the 0.25 that HS, mHS and pHS assume.

Decision: with the plan setting `half_sibs_need_both_parents`, on by default and in both
shared plans, an MHS or PHS pair counts toward `HS`, `mHS` and `pHS` only when both people
have a known mother and a known father. A known parent is one with a row in the pedigree
file; the check step sets every other parent to unknown (`prepare_pedigree`).

- It is a plan setting, not a site setting, so every site uses the same rule. Both shared
  plans state it, so the plan checksum covers it.
- The cohort step writes the pairs kept and dropped per relationship to
  `2_cohort/half_sib_pairs.tsv`, and `run.yaml` records them under `half_sib_pairs`. The
  export keeps that entry, so sites can compare how many pairs the rule removed.
- The sandwich SE does not change. EPIMIGHT sums over every pedigree pair up to
  `max_degree` with no category filter (`R/SandwichAnalysis-class.R:548` calls
  `calculate_pair_variances` without `categories`, which then selects by `max_degree`,
  `:482-485`, at EPIMIGHT efee10e). A pair the rule drops is still related, so it stays
  in the sandwich.
- A child whose register records two mothers has its father set to unknown (step 0,
  1.3), so it is no one's half sib while the setting is on.
- Relationships built through a half-sib link should get a matching rule in a later
  change. pedigreegraph's `Av` and `1C` can include one, as for an aunt who is a half sib
  of both parents (`GLOSSARY.md:260` at pedigreegraph v0.16.0). This change leaves them
  untouched.
