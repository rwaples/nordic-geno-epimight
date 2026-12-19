# Step 4, tables: EPIMIGHT's raw results as h2.tsv, rg.tsv and cif.tsv (runner decisions
# O1-O11, with analysis_id on every row, D16), plus cohort_summary.tsv and run.yaml. cif.tsv
# ends with each trait's CIFs with and without relatives, whose analysis_id is NA.
#
# Rows come from the cohort table, not from what EPIMIGHT returned (O8): every analysis
# gets a row per stratum of its index trait and a pooled row. Each call's outcome is first
# checked against a prediction made from the cohort table and the other calls' results:
# an error EPIMIGHT was bound to raise becomes NA rows with a note naming the cause; any
# other error, or a predicted error that did not happen, stops the run.

NOTES <- list(
  no_positive_h2 = "no age with positive h2",
  no_h2_at_end = paste("no usable h2 at age %d, the last age the CIFs share (h2 not above",
                       "1e-10 there, or its SE not finite); an earlier age is not read"),
  stratum_no_affected_relative = "no proband in this stratum with a %s relative affected by %s",
  stratum_no_case = "no case of %s among this stratum's probands with a %s relative affected by %s",
  sandwich_negative = "sandwich variance negative; interval unavailable",
  rhh_sandwich_missing = "rhh sandwich SE unavailable; no rhh interval",
  rg_absent = "rg needs both h2 and a shared age",
  rg_not_finite = "rg not finite at its read ages",
  not_pooled = "%d of %d strata did not enter the pool",
  no_relative_rows = "no %s rows for trait %s",
  no_proband_relative_rows = "no proband of %s has a %s row for %s",
  no_affected_relative = "no proband with a %s relative affected by %s",
  no_proband = "no proband with rows for %s",
  no_case = "no case of %s",
  no_case_with_relative = "no case of %s among probands with a %s relative affected by %s",
  rg_join_empty = "no age shared by the CIFs and both h2 tables",
  no_poolable_stratum = "no stratum with a usable h2 and a positive SE at the end of its h2 table",
  no_rg_h2 = "no stratum of %s has a usable h2 at the end of its h2 table",
  no_poolable_rg = "no stratum with a finite rg and SE to pool"
)
# The text of the EPIMIGHT stop each predicted cause must produce (Pipeline-class.R).
STOP_MESSAGES <- c(
  no_relative_rows = "No family history TTE data found",
  no_proband_relative_rows = "No proband of trait",
  no_affected_relative = "No probands with at least 1 relative",
  no_proband = "No proband TTE data found for trait",
  no_case = "No proband has a cause-1 event",
  no_case_with_relative = "No proband has a cause-1 event",
  rg_join_empty = "After joining all cif and h2 results no data was left",
  no_poolable_stratum = "No stratum has a usable h2 with a positive SE at the end of its h2 table",
  no_rg_h2 = "No stratum of the h2 for trait"
)
ESTIMATE_RENAME <- c(se = "se_native", sandwich_se = "se_sandwich", sandwich_l95 = "l95_sandwich",
                     sandwich_u95 = "u95_sandwich")
# rhh's SEs and interval on rg rows, named as the rg ones are; its native interval is dropped
# as rg's is.
RHH_RENAME <- c(rhh_se = "rhh_se_native", rhh_sandwich_se = "rhh_se_sandwich",
                rhh_sandwich_l95 = "rhh_l95_sandwich", rhh_sandwich_u95 = "rhh_u95_sandwich")
CIF_RENAME <- c(se = "se_native", l95 = "l95_native", u95 = "u95_native")

h2_columns <- function(stratify) {
  c("analysis_id", "relationship", "relatedness", "trait", "level", stratify, "age_min",
    "age_max", "n_strata", "h2", "se_sandwich", "l95_sandwich", "u95_sandwich", "se_native",
    "note")
}
rg_columns <- function(stratify) {
  c("analysis_id", "relationship", "relatedness", "index_trait", "relatives_trait", "level",
    stratify, "age_min", "age_max", "n_strata", "rg", "se_sandwich", "l95_sandwich",
    "u95_sandwich", "se_native", "rhh", "rhh_se_sandwich", "rhh_l95_sandwich",
    "rhh_u95_sandwich", "rhh_se_native", "h2_index_at_age", "h2_relatives_at_age", "note")
}
cif_columns <- function(stratify) {
  c("analysis_id", "cohort", "relationship", "index_trait", "relatives_trait", stratify, "age",
    "cif", "se_native", "l95_native", "u95_native", "cases")
}

# `d` with exactly `columns`, in order; absent ones are NA.
conform <- function(d, columns) {
  d <- copy(as.data.table(d))
  for (col in setdiff(columns, names(d))) set(d, j = col, value = NA)
  d[, ..columns]
}

cause <- function(code, ...) list(code = code, text = sprintf(NOTES[[code]], ...))

# Strata per trait; per trait and relationship, the cohort-table rows and those with an
# affected relative; and per CIF curve the jobs draw and stratum, its probands and cases. These
# decide EPIMIGHT's empty-cohort stops (get_tte, Pipeline-class.R:838-919 at f0d23aa) and its
# no-case stop (run_cif, :1005); a stratum without a case has no CIF row.
cohort_facts <- function(cohort, stratify, jobs) {
  curves <- unique(jobs[kind == "cif", .(index_trait, relatives_trait, relationship)])
  list(
    strata = cohort[, unique(.SD), by = trait, .SDcols = stratify],
    relatives = cohort[, .(rows = .N, affected = sum(relatives_n_trait > 0)),
                       by = .(trait, relationship = relatives_kind)],
    curves = curve_counts(cohort, stratify, curves),
    links = curve_links(cohort, curves)
  )
}

# Per family-history or cross curve, the relatives rows get_tte joins to the index trait's
# probands (each person's first row, an inner join on person, rwaples/epimight#13) and how many
# of them have an affected relative.
curve_links <- function(cohort, curves) {
  curves <- curves[!is.na(relationship)]
  empty <- data.table(index_trait = character(), relatives_trait = character(),
                      relationship = character(), rows = integer(), affected = integer())
  rbindlist(c(list(empty), lapply(seq_len(nrow(curves)), function(k) {
    curve <- curves[k]
    probands <- cohort[trait == curve$index_trait, unique(person_id)]
    rows <- unique(cohort[trait == curve$relatives_trait & relatives_kind == curve$relationship],
                   by = "person_id")
    joined <- rows[person_id %in% probands]
    data.table(curve, rows = nrow(joined), affected = sum(joined$relatives_n_trait > 0))
  })), use.names = TRUE)
}

# A curve's probands as get_tte takes them: each person's first row of the index trait, kept
# only with an affected relative of the relationship when the curve has one.
curve_counts <- function(cohort, stratify, curves) {
  first <- unique(cohort[, c("trait", "person_id", "trait_status", stratify), with = FALSE],
                  by = c("trait", "person_id"))
  rbindlist(lapply(seq_len(nrow(curves)), function(k) {
    curve <- curves[k]
    probands <- first[trait == curve$index_trait]
    if (!is.na(curve$relationship)) {
      affected <- cohort[trait == curve$relatives_trait & relatives_kind == curve$relationship &
                           relatives_n_trait > 0, .(person_id)]
      probands <- probands[affected, on = "person_id", nomatch = NULL]
    }
    counts <- probands[, .(probands = .N, cases = sum(trait_status == 1L)), keyby = stratify]
    counts[, names(curve) := curve]
  }), use.names = TRUE)
}

curve_rows <- function(facts, index, relatives = NA, kind = NA) {
  facts$curves[index_trait == index & relatives_trait %in% relatives & relationship %in% kind]
}

# get_tte's stops on a curve's relatives, in its order: no relatives rows, none of them an index
# trait proband's, none of those with an affected relative.
cohort_cause <- function(facts, index, of_trait, of_relationship) {
  r <- facts$relatives[trait == of_trait & relationship == of_relationship]
  if (nrow(r) == 0) return(cause("no_relative_rows", of_relationship, of_trait))
  link <- facts$links[index_trait == index & relatives_trait == of_trait &
                        relationship == of_relationship]
  if (nrow(link) != 1) {
    stop(sprintf("no relatives link for %s, %s and %s; cohort_facts builds one per CIF job",
                 index, of_trait, of_relationship))
  }
  if (link$rows == 0) return(cause("no_proband_relative_rows", index, of_relationship, of_trait))
  if (link$affected == 0) return(cause("no_affected_relative", of_relationship, of_trait))
  NULL
}

# The stop EPIMIGHT raises on one CIF curve, in get_tte's and run_cif's order: no proband,
# the relatives' empty-cohort stops, then no case.
curve_cause <- function(facts, index, relatives = NA, relationship = NA) {
  if (nrow(curve_rows(facts, index)) == 0) return(cause("no_proband", index))
  if (!is.na(relationship)) {
    found <- cohort_cause(facts, index, relatives, relationship)
    if (!is.null(found)) return(found)
  }
  if (sum(curve_rows(facts, index, relatives, relationship)$cases) > 0) return(NULL)
  if (is.na(relationship)) {
    cause("no_case", index)
  } else {
    cause("no_case_with_relative", index, relationship, relatives)
  }
}

# The first stop of an h2 call, which draws the population curve and then the family history
# (native_h2, Pipeline-class.R:431-432 at f0d23aa).
h2_cause <- function(facts, trait, relationship) {
  curve_cause(facts, trait) %||% curve_cause(facts, trait, trait, relationship)
}

last_rows <- function(d, stratify) d[order(age)][, .SD[.N], by = stratify]

RG_AGES <- c("age_kc", "age_kf", "age_h2_t1", "age_h2_t2")

# Each stratum's h2 table end, as h2_table_end finds it (Pipeline-class.R:147-152 at f0d23aa):
# the last age its population and family-history CIFs share. NULL when either curve is missing.
h2_table_end <- function(results, trait, rel, stratify) {
  keys <- c("age", stratify)
  pop <- results[[job_id("cif", trait)]]
  fh <- results[[job_id("cif", trait, trait, rel)]]
  if (is.null(pop) || is.null(fh)) return(NULL)
  merge(pop[, ..keys], fh[, ..keys], by = keys)[, .(age = max(age)), by = stratify]
}

# Each stratum's h2 row at its table end, where EPIMIGHT reads the headline, the last-age pool
# and rg's h2 (rwaples/epimight#17); a stratum whose row there was dropped (h2 not above 1e-10,
# or its SE or interval not finite) has none. NULL when a table is missing.
h2_at_end <- function(results, trait, rel, stratify) {
  h2 <- results[[job_id("h2", trait, trait, rel)]]
  ends <- h2_table_end(results, trait, rel, stratify)
  if (is.null(h2) || is.null(ends)) return(NULL)
  merge(ends, h2, by = c(stratify, "age"))
}

# Each stratum's rg inputs as rg_estimates reads them (Pipeline-class.R:86-116 at f0d23aa),
# each at its own last age: the index trait's population and cross curves at the last age they
# share (age_kc), the relatives trait's population curve at its last age (age_kf), and each h2
# at its table end (age_h2_t1, age_h2_t2, and the h2 values there), joined on the strata; a
# stratum without an h2 row at its table end has no rg. NULL when one of the tables is missing.
rg_ages <- function(results, i, j, rel, stratify) {
  keys <- c("age", stratify)
  pop_i <- results[[job_id("cif", i)]]
  cross <- results[[job_id("cif", i, j, rel)]]
  pop_j <- results[[job_id("cif", j)]]
  h2_i <- h2_at_end(results, i, rel, stratify)
  h2_j <- h2_at_end(results, j, rel, stratify)
  if (any(vapply(list(pop_i, cross, pop_j, h2_i, h2_j), is.null, logical(1)))) {
    return(NULL)
  }
  last_age <- function(d, name) setnames(last_rows(d[, ..keys], stratify), "age", name)
  at_end <- function(d, age_name, h2_name) {
    setnames(d[, c(keys, "h2"), with = FALSE], c("age", "h2"), c(age_name, h2_name))
  }
  Reduce(function(a, b) merge(a, b, by = stratify), list(
    last_age(merge(pop_i[, ..keys], cross[, ..keys], by = keys), "age_kc"),
    last_age(pop_j, "age_kf"),
    at_end(h2_i, "age_h2_t1", "h2_index_at_age"),
    at_end(h2_j, "age_h2_t2", "h2_relatives_at_age")
  ))
}

# The strata and the four read ages, as numbers, for comparing a rebuild with EPIMIGHT's rg.
rg_age_keys <- function(d, stratify) {
  d <- unique(d[, c(stratify, RG_AGES), with = FALSE])
  for (col in RG_AGES) set(d, j = col, value = as.numeric(d[[col]]))
  d
}

# rg_ages for every rg call, by its job id; computed once and shared.
all_rg_ages <- function(jobs, results, stratify) {
  rg <- jobs[kind == "rg"]
  stats::setNames(lapply(seq_len(nrow(rg)), function(k) {
    rg_ages(results, rg$index_trait[k], rg$relatives_trait[k], rg$relationship[k], stratify)
  }), rg$job)
}

rg_ages_of <- function(ages, i, j, rel) ages[[job_id("rg", i, j, rel)]]

# Whether no stratum of an rg call has a finite rg and SE, so nothing can be pooled.
# EPIMIGHT does not stop then (run_meta sums over nothing, Analysis-class.R:96-101), so the
# pooled row is NA with a note whatever the pooled call returned.
nothing_to_pool <- function(rg) {
  !is.null(rg) && nrow(rg[is.finite(rg) & is.finite(se)]) == 0
}

predict_stop <- function(job, facts, results, stratify, ages) {
  rel <- job$relationship
  switch(job$kind,
    cif = curve_cause(facts, job$index_trait, job$relatives_trait, rel),
    # The population curve's probands, split by `cohort`: the same stops.
    cif_relatives = curve_cause(facts, job$index_trait),
    h2 = h2_cause(facts, job$index_trait, rel),
    h2_pooled = {
      found <- h2_cause(facts, job$index_trait, rel)
      at_end <- h2_at_end(results, job$index_trait, rel, stratify)
      if (is.null(found) && !is.null(at_end)) {
        usable <- at_end[is.finite(h2) & is.finite(se) & se > 0]
        if (nrow(usable) == 0) found <- cause("no_poolable_stratum")
      }
      found
    },
    rg = ,
    rg_pooled = {
      # rg_estimates draws both population curves, both h2s, then the cross curve (:89-93),
      # then reads each h2 at its table end (h2_last_row): the relatives trait's first, as
      # join_strata forces its `y` before its `x`, then joins the strata.
      i <- job$index_trait
      j <- job$relatives_trait
      found <- curve_cause(facts, i) %||% curve_cause(facts, j) %||%
        curve_cause(facts, i, i, rel) %||% curve_cause(facts, j, j, rel) %||%
        curve_cause(facts, i, j, rel)
      for (t in c(j, i)) {
        at_end <- h2_at_end(results, t, rel, stratify)
        if (is.null(found) && !is.null(at_end) && nrow(at_end) == 0) found <- cause("no_rg_h2", t)
      }
      at <- rg_ages_of(ages, job$index_trait, job$relatives_trait, rel)
      if (is.null(found) && !is.null(at) && nrow(at) == 0) found <- cause("rg_join_empty")
      found
    }
  )
}

# Each errored job's note, and a STOP for every outcome its prediction did not match.
classify_jobs <- function(jobs, facts, results, stratify,
                          ages = all_rg_ages(jobs, results, stratify)) {
  notes <- list()
  findings <- list()
  for (k in seq_len(nrow(jobs))) {
    job <- jobs[k]
    predicted <- predict_stop(job, facts, results, stratify, ages)
    stratum_rg <- results[[job_id("rg", job$index_trait, job$relatives_trait, job$relationship)]]
    process_failed <- isTRUE(any(startsWith(job$error, c(FORK_FAILED, WORKER_FAILED))))
    if (job$kind == "rg_pooled" && is.null(predicted) && !process_failed &&
          nothing_to_pool(stratum_rg)) {
      notes[[job$job]] <- NOTES$no_poolable_rg
      next
    }
    expected <- if (is.null(predicted)) NA_character_ else STOP_MESSAGES[[predicted$code]]
    if (job$status == "ok" && !is.null(predicted)) {
      unmet <- finding("epimight_prediction_unmet",
                       sprintf("%s ran, but the kit predicted EPIMIGHT would stop on it: %s",
                               job$job, predicted$text))
      findings <- c(findings, list(unmet))
    } else if (job$status == "error" && !isTRUE(grepl(expected, job$error, fixed = TRUE))) {
      unpredicted <- finding("epimight_error_unpredicted",
                             sprintf(paste("%s stopped with an error the kit did not predict:",
                                           "%s (predicted: %s)"),
                                     job$job, job$error, if (is.na(expected)) "none" else expected))
      findings <- c(findings, list(unpredicted))
    } else if (job$status == "error") {
      notes[[job$job]] <- predicted$text
    } else if (job$kind == "rg") {
      at <- ages[[job$job]]
      if (!is.null(at)) {
        # EPIMIGHT drops a stratum whose rg comes out NA or infinite
        # (GeneticCorrelationAnalysis-class.R:97-98), so a rebuilt stratum may have no rg row.
        used <- rg_age_keys(results[[job$job]], stratify)
        rebuilt <- rg_age_keys(at, stratify)[unique(used[, ..stratify]), on = stratify,
                                             nomatch = NULL]
        differ <- nrow(fsetdiff(rebuilt, used)) + nrow(fsetdiff(used, rebuilt))
        if (differ > 0) {
          mismatch <- finding("rg_age_rebuild_mismatch",
                              sprintf(paste("%s: the rebuilt rg strata and ages differ from",
                                            "EPIMIGHT's in %d rows (%d rebuilt, %d in its rg)"),
                                      job$job, differ, nrow(rebuilt), nrow(used)))
          findings <- c(findings, list(mismatch))
        }
      }
    }
  }
  list(notes = notes, findings = collect(findings), ages = ages)
}

join_notes <- function(...) {
  parts <- list(...)
  out <- do.call(paste, c(lapply(parts, function(p) ifelse(is.na(p), "", p)), sep = "; "))
  out <- gsub("^(; )+|(; )+$", "", gsub("(; ){2,}", "; ", out))
  ifelse(out == "", NA_character_, out)
}

sandwich_missing <- function(d) d$present & !is.finite(d$se_sandwich)
# A finite rhh without a sandwich SE (EPIMIGHT gives NA for a negative variance).
rhh_sandwich_missing <- function(d) is.finite(d$rhh) & !is.finite(d$rhh_se_sandwich)

# EPIMIGHT's rg results carry rhh's sandwich columns only with rhh_sandwich = TRUE, which the
# epimight step sets; without them every rhh would be noted as missing its SE.
need_rhh_sandwich <- function(d, id) {
  if (!("rhh_sandwich_se" %in% names(d))) {
    stop(sprintf("%s has no rhh_sandwich_se; EPIMIGHT must run with rhh_sandwich = TRUE", id),
         call. = FALSE)
  }
  d
}

missing_rows <- function(expected, note) {
  copy(expected)[, `:=`(level = "stratum", n_strata = 0L, note = note)]
}

pooled_values <- function(d, estimate, expected) {
  d <- copy(d)
  setnames(d, names(ESTIMATE_RENAME), ESTIMATE_RENAME, skip_absent = TRUE)
  setnames(d, names(RHH_RENAME), RHH_RENAME, skip_absent = TRUE)
  missing <- expected - d$n_strata
  d[, note := join_notes(
    if (missing > 0) sprintf(NOTES$not_pooled, missing, expected) else NA_character_,
    if (!is.finite(se_sandwich) && is.finite(d[[estimate]])) NOTES$sandwich_negative else NA
  )]
  d
}

h2_block <- function(a, facts, results, notes, stratify) {
  trait <- a$trait
  rel <- a$relationship
  expected <- facts$strata[trait == a$trait, ..stratify]
  identity <- list(analysis_id = a$analysis_id, relationship = rel,
                   relatedness = RELATIONSHIPS$relatedness[RELATIONSHIPS$relationship == rel],
                   trait = trait)
  id <- job_id("h2", trait, trait, rel)
  if (!is.null(notes[[id]])) {
    strata <- missing_rows(expected, notes[[id]])
  } else {
    # The headline is the row at the stratum's h2 table end (run_h2's sandwich columns, the
    # pool); a stratum whose row there was dropped has none, though earlier rows may exist.
    last <- h2_at_end(results, trait, rel, stratify)
    setnames(last, names(ESTIMATE_RENAME), ESTIMATE_RENAME)
    last[, present := TRUE]
    ends <- setnames(h2_table_end(results, trait, rel, stratify), "age", "table_end")
    with_rows <- unique(results[[id]][, ..stratify])[, any_row := TRUE]
    counts <- curve_rows(facts, trait, trait, rel)[, c(stratify, "probands", "cases"), with = FALSE]
    strata <- Reduce(function(x, y) merge(x, y, by = stratify, all.x = TRUE),
                     list(expected, last, ends, with_rows, counts))
    strata[is.na(present), present := FALSE]
    strata[is.na(any_row), any_row := FALSE]
    strata[is.na(probands), `:=`(probands = 0L, cases = 0L)]
    strata[, `:=`(level = "stratum", age_min = age, age_max = age, n_strata = as.integer(present))]
    strata[, note := join_notes(
      ifelse(!present & probands == 0, sprintf(NOTES$stratum_no_affected_relative, rel, trait),
             NA),
      ifelse(!present & probands > 0 & cases == 0,
             sprintf(NOTES$stratum_no_case, trait, rel, trait), NA),
      ifelse(!present & cases > 0 & !any_row, NOTES$no_positive_h2, NA),
      ifelse(!present & cases > 0 & any_row,
             sprintf(NOTES$no_h2_at_end, as.integer(table_end)), NA),
      ifelse(sandwich_missing(strata), NOTES$sandwich_negative, NA)
    )]
  }
  pooled_id <- job_id("h2_pooled", trait, trait, rel)
  pooled <- if (!is.null(notes[[pooled_id]])) {
    data.table(note = notes[[pooled_id]])
  } else {
    pooled_values(results[[pooled_id]], "h2", nrow(expected))
  }
  pooled[, level := "pooled"]
  columns <- h2_columns(stratify)
  rbind(conform(strata[, (names(identity)) := identity], columns),
        conform(pooled[, (names(identity)) := identity], columns))
}

rg_block <- function(a, facts, results, notes, stratify, ages) {
  i <- a$trait
  j <- a$relatives_trait
  rel <- a$relationship
  expected <- facts$strata[trait == i, ..stratify]
  identity <- list(analysis_id = a$analysis_id, relationship = rel,
                   relatedness = RELATIONSHIPS$relatedness[RELATIONSHIPS$relationship == rel],
                   index_trait = i, relatives_trait = j)
  id <- job_id("rg", i, j, rel)
  if (!is.null(notes[[id]])) {
    strata <- missing_rows(expected, notes[[id]])
  } else {
    rg <- copy(need_rhh_sandwich(results[[id]], id))
    setnames(rg, names(ESTIMATE_RENAME), ESTIMATE_RENAME)
    setnames(rg, names(RHH_RENAME), RHH_RENAME, skip_absent = TRUE)
    rg[, present := TRUE]
    h2_at <- rg_ages_of(ages, i, j, rel)[, c(stratify, "h2_index_at_age", "h2_relatives_at_age"),
                                         with = FALSE]
    strata <- merge(merge(expected, rg, by = stratify, all.x = TRUE), h2_at, by = stratify,
                    all.x = TRUE)
    strata[is.na(present), present := FALSE]
    strata[, `:=`(level = "stratum", age_min = pmin(age_kc, age_kf, age_h2_t1, age_h2_t2),
                  age_max = pmax(age_kc, age_kf, age_h2_t1, age_h2_t2),
                  n_strata = as.integer(present))]
    strata[, note := join_notes(ifelse(!present & is.na(h2_index_at_age), NOTES$rg_absent, NA),
                                ifelse(!present & !is.na(h2_index_at_age), NOTES$rg_not_finite,
                                       NA),
                                ifelse(sandwich_missing(strata), NOTES$sandwich_negative, NA),
                                ifelse(rhh_sandwich_missing(strata),
                                       NOTES$rhh_sandwich_missing, NA))]
  }
  pooled_id <- job_id("rg_pooled", i, j, rel)
  pooled <- if (!is.null(notes[[pooled_id]])) {
    data.table(note = notes[[pooled_id]])
  } else {
    entered <- strata[is.finite(rg) & is.finite(se_native)]
    d <- copy(need_rhh_sandwich(results[[pooled_id]], pooled_id))[, n_strata := nrow(entered)]
    d <- pooled_values(d, "rg", nrow(expected))[, `:=`(age_min = min(entered$age_min),
                                                       age_max = max(entered$age_max))]
    d[, note := join_notes(note, ifelse(rhh_sandwich_missing(d), NOTES$rhh_sandwich_missing,
                                        NA))]
  }
  pooled[, level := "pooled"]
  columns <- rg_columns(stratify)
  rbind(conform(strata[, (names(identity)) := identity], columns),
        conform(pooled[, (names(identity)) := identity], columns))
}

# One CIF result as cif.tsv rows, with `identity`'s columns set; NULL for no result.
as_cif_rows <- function(d, identity, stratify) {
  if (is.null(d)) {
    return(NULL)
  }
  d <- copy(d)
  setnames(d, names(CIF_RENAME), CIF_RENAME)
  # Full length, so a column EPIMIGHT left NA (logical) takes the identity's type.
  d[, (names(identity)) := lapply(identity, rep, nrow(d))]
  conform(d, cif_columns(stratify))
}

cif_rows <- function(a, results, stratify) {
  curves <- if (a$analysis == "h2") {
    list(list("population", a$trait, NA, NA),
         list("family_history", a$trait, a$trait, a$relationship))
  } else {
    list(list("population", a$trait, NA, NA), list("population", a$relatives_trait, NA, NA),
         list("cross", a$trait, a$relatives_trait, a$relationship))
  }
  rbindlist(lapply(curves, function(cv) {
    as_cif_rows(results[[job_id("cif", cv[[2]], cv[[3]], cv[[4]])]],
                list(analysis_id = a$analysis_id, cohort = cv[[1]], relationship = cv[[4]],
                     index_trait = cv[[2]], relatives_trait = cv[[3]]),
                stratify)
  }))
}

# Every cif_relatives result as cif.tsv rows: its `cohort` stratum (with_relatives or
# without_relatives) is the curve, and the trait is both index_trait and relatives_trait. They
# belong to no analysis.
relatives_cif_rows <- function(jobs, results, stratify) {
  jobs <- jobs[kind == "cif_relatives"]
  rbindlist(lapply(seq_len(nrow(jobs)), function(k) {
    as_cif_rows(results[[jobs$job[k]]],
                list(analysis_id = NA_character_, relationship = jobs$relationship[k],
                     index_trait = jobs$index_trait[k], relatives_trait = jobs$index_trait[k]),
                stratify)
  }))
}

# The unrounded tables, or NULL with the findings that stop the run.
build_tables <- function(analyses, cohort, epimight, stratify) {
  facts <- cohort_facts(cohort, stratify, epimight$jobs)
  results <- epimight$results
  verdict <- classify_jobs(epimight$jobs, facts, results, stratify)
  if (has_stop(verdict$findings)) {
    return(list(tables = NULL, findings = verdict$findings))
  }
  h2 <- rbindlist(lapply(which(analyses$analysis == "h2"), function(k) {
    h2_block(analyses[k], facts, results, verdict$notes, stratify)
  }))
  rg <- rbindlist(lapply(which(analyses$analysis == "rg"), function(k) {
    rg_block(analyses[k], facts, results, verdict$notes, stratify, verdict$ages)
  }))
  cif <- rbindlist(c(lapply(seq_len(nrow(analyses)), function(k) {
    cif_rows(analyses[k], results, stratify)
  }), list(relatives_cif_rows(epimight$jobs, results, stratify))))
  list(tables = list(h2 = conform(h2, h2_columns(stratify)),
                     rg = conform(rg, rg_columns(stratify)),
                     cif = conform(cif, cif_columns(stratify))),
       findings = verdict$findings)
}

# Doubles rounded to 6 significant digits (O11); integers and text unchanged.
write_rounded <- function(d, path) {
  d <- copy(d)
  doubles <- names(d)[vapply(d, is.double, logical(1))]
  for (col in doubles) set(d, j = col, value = signif(d[[col]], 6))
  fwrite(d, path, sep = "\t", na = "NA", quote = FALSE)
}

run_tables <- function(study_path, out, dir) {
  inputs <- readRDS(file.path(step_dir(out, "check"), "inputs.rds"))
  study <- inputs$study
  epimight <- readRDS(file.path(step_dir(out, "epimight"), "results.rds"))
  cohort <- read_cohort(file.path(step_dir(out, "cohort"), "cohort.tsv"), study$stratify)
  built <- build_tables(inputs$analyses, cohort, epimight, stratum_columns(study$stratify))
  write_findings(built$findings, file.path(dir, "findings.tsv"))
  if (is.null(built$tables)) {
    cat(paste0("  ", format_findings(built$findings), "\n"), sep = "")
    return(FALSE)
  }
  tables <- lapply(built$tables, strata_out, study$stratify)
  saveRDS(tables, file.path(dir, "tables.rds"))
  for (name in names(tables)) {
    write_rounded(tables[[name]], file.path(out, paste0(name, ".tsv")))
  }
  file.copy(file.path(step_dir(out, "cohort"), "cohort_summary.tsv"),
            file.path(out, "cohort_summary.tsv"), overwrite = TRUE)
  yaml::write_yaml(run_record(out, inputs, epimight, tables), file.path(out, "run.yaml"))
  h2 <- tables$h2
  cat(sprintf("tables: h2 %d rows (%d with an estimate), rg %d rows (%d), cif %d rows\n",
              nrow(h2), sum(is.finite(h2$h2)), nrow(tables$rg),
              sum(is.finite(tables$rg$rg)), nrow(tables$cif)))
  TRUE
}

# run.yaml (O9): what ran, on what, with which settings, and how it went.
run_record <- function(out, inputs, epimight, tables) {
  check <- yaml::read_yaml(file.path(step_dir(out, "check"), "run.yaml"))
  check_findings <- fread(file.path(step_dir(out, "check"), "findings.tsv"))
  half_sibs <- fread(file.path(step_dir(out, "cohort"), "half_sib_pairs.tsv"))
  jobs <- epimight$jobs
  study <- inputs$study
  count <- function(d, estimate) list(rows = nrow(d), estimated = sum(is.finite(d[[estimate]])))
  relatedness <- stats::setNames(RELATIONSHIPS$relatedness, RELATIONSHIPS$relationship)
  list(
    site = study$site,
    plan_checksum = check$plan_checksum,
    kit = kit_source(),
    installed = epimight$installed,
    r_version = epimight$r_version,
    inputs = check$inputs,
    settings = list(
      stratify = study$stratify, birth_year_bin = study$birth_year_bin,
      study_end = format(study$study_end), max_degree = study$max_degree,
      half_sibs_need_both_parents = study$half_sibs_need_both_parents,
      threads = study$threads,
      epimight_runs = epimight$split$runs, epimight_threads_per_run = epimight$split$threads,
      multiple_births = multiple_birth_source(study$multiple_birth_column)$description,
      pooling = POOLED_METHOD, ages = "floored to whole years",
      relatedness = as.list(relatedness[unique(inputs$analyses$relationship)])
    ),
    analyses = lapply(seq_len(nrow(inputs$analyses)), function(k) as.list(inputs$analyses[k])),
    population = length(inputs$population),
    half_sib_pairs = stats::setNames(lapply(seq_len(nrow(half_sibs)), function(k) {
      list(kept = half_sibs$pairs_kept[k], dropped = half_sibs$pairs_dropped[k])
    }), half_sibs$relationship),
    warnings = lapply(split(check_findings[severity == "WARN"], by = "code"), function(f) {
      list(count = sum(f$count), message = f$message[1])
    }),
    epimight = list(
      calls = nrow(jobs), ok = sum(jobs$status == "ok"),
      expected_stops = sum(jobs$status == "error"),
      sandwich_batch_sizes = as.integer(sort(unique(stats::na.omit(jobs$sandwich_batch_size)))),
      sandwich_passes_max = as.integer(max(c(0, jobs$sandwich_passes), na.rm = TRUE)),
      wall_seconds = round(epimight$wall_seconds, 1)
    ),
    outputs = list(h2 = count(tables$h2, "h2"), rg = count(tables$rg, "rg"),
                   cif = list(rows = nrow(tables$cif)))
  )
}
