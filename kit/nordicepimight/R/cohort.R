# Step 2, cohort: builds EPIMIGHT's cohort table from the checked inputs. One row per
# proband, trait and relationship, for every trait an analysis names and every
# relationship any analysis uses (D8): the proband's status and whole-year age after the
# trait's rules, how many relatives of that relationship have a row in the trait file
# (relatives_n) and how many of them have status 1 (relatives_n_trait), and the strata.
# It also writes relatives_n.tsv, one row per proband and trait with relatives_n for each
# of the eight relationships, from which the epimight step draws each trait's CIF with and
# without relatives.

COHORT_COLUMNS <- c("person_id", "trait", "trait_status", "trait_age", "relatives_kind",
                    "relatives_n", "relatives_n_trait")

# The relatives' window for each trait and relationship: relative_windows.tsv, else the
# trait's max_followup_relatives.
relatives_window <- function(traits, relationships, windows) {
  grid <- CJ(trait = traits$trait, relationship = relationships)
  grid[traits, default := i.max_followup_relatives, on = "trait"]
  grid[, w := default]
  if (!is.null(windows)) {
    grid[windows, w := i.max_followup_relatives, on = c("trait", "relationship")]
  }
  grid[, .(trait, relationship, w)]
}

# Per pedigree row, how many of its relatives in `p` (one relationship's pairs, as
# relative_pairs gives them) have a status, and how many have status 1. `status` holds each
# pedigree row's status, NA for none. Returns list(all, affected).
relative_counts <- function(p, status) {
  s <- status[p$relative]
  counted <- !is.na(s)
  n <- length(status)
  list(all = tabulate(p$person[counted], n), affected = tabulate(p$person[counted & s == 1L], n))
}

# For one trait and relationship, the pairs in `p` whose person has a row in the trait's
# file (`has_row`, per pedigree row), by the relative's birth decade (`decade`, per
# pedigree row): how many there are and how many of the relatives have no row in that file,
# so never count for the trait (#1).
pair_coverage <- function(p, has_row, decade, relationship) {
  relatives <- p$relative[has_row[p$person]]
  d <- data.table(relative_birth_decade = decade[relatives], missing = !has_row[relatives])
  counts <- d[, .(pairs = .N, relative_no_trait_row = sum(missing)),
              keyby = relative_birth_decade]
  set(counts, j = "relationship", value = rep(relationship, nrow(counts)))
  setcolorder(counts, "relationship")[]
}

# Calls `each(part)` with the cohort table one part at a time, each part one trait and
# relationship, so the whole table, the probands times the traits times the relationships,
# is never in memory. Parts come in the table's order: by trait, relationship and
# person_id, each sorted as data.table sorts text (C locale). Then, per trait, calls
# `each_trait(counts)` with its rows of relatives_n.tsv: the part's proband columns and
# strata, and relatives_n for each of the eight relationships (RELATIVES_N_COLUMNS). Every
# relationship is built for those; only the analyses' go into the cohort table. People are
# counted by their pedigree row. Returns list(rules_log, coverage, half_sibs), coverage and
# half_sibs (as relative_pairs gives it) over all eight relationships.
cohort_parts <- function(inputs, each, each_trait) {
  study <- inputs$study
  strata <- stratum_columns(study$stratify)
  used <- unique(c(inputs$analyses$trait, inputs$analyses$relatives_trait))
  traits <- inputs$traits[trait %in% used]
  relationships <- sort(RELATIONSHIPS$relationship, method = "radix")
  analysed <- unique(inputs$analyses$relationship)
  pedigree <- inputs$pedigree
  n <- nrow(pedigree)
  related <- relative_pairs(pedigree, relationships, study$half_sibs_need_both_parents)
  pairs <- related$pairs
  windows <- relatives_window(traits, relationships, inputs$relative_windows)
  decade <- data.table::year(pedigree$birth_date) %/% 10L * 10L
  # A trait file's rows with each person's pedigree row and birth date.
  rows_of <- function(file) {
    d <- inputs$trait_data[[file]][, .(id, status, age)]
    d[, ped_row := chmatch(id, pedigree$id)]
    d[, birth_date := pedigree$birth_date[ped_row]]
  }

  logs <- list()
  coverage <- list()
  for (i in order(traits$trait, method = "radix")) {
    def <- traits[i]
    rows <- rows_of(def$file_path)
    onsets <- if (def$exclude_trait2 != "none") {
      rows_of(inputs$traits[trait == def$trait2, file_path])[status == 1L]
    }
    ruled <- apply_rules(rows, def, onsets, study$study_end)
    probands <- setorderv(ruled$probands, "id")
    has_row <- logical(n)
    has_row[rows$ped_row] <- TRUE
    trait_counts <- probands[, .(person_id = id, trait = def$trait, trait_status = status,
                                 trait_age = as.integer(floor(age)))]
    for (s in strata) set(trait_counts, j = s, value = pedigree[[s]][probands$ped_row])
    covered <- list()
    for (rel in relationships) {
      w <- windows[trait == def$trait & relationship == rel, w]
      relatives <- relatives_status(rows, probands, def, w, study$study_end)
      relative_status <- rep(NA_integer_, n)
      relative_status[relatives$relative_row] <- relatives$relative_status
      counts <- relative_counts(pairs[[rel]], relative_status)
      set(trait_counts, j = paste0("relatives_n_", rel), value = counts$all[probands$ped_row])
      if (rel %chin% analysed) {
        part <- trait_counts[, c("person_id", "trait", "trait_status", "trait_age",
                                 strata), with = FALSE]
        part[, `:=`(relatives_kind = rel, relatives_n = counts$all[probands$ped_row],
                    relatives_n_trait = counts$affected[probands$ped_row])]
        each(setcolorder(part, c(COHORT_COLUMNS, strata)))
      }
      covered[[rel]] <- pair_coverage(pairs[[rel]], has_row, decade, rel)
    }
    each_trait(setcolorder(trait_counts, c("person_id", "trait", "trait_status", "trait_age",
                                           strata, RELATIVES_N_COLUMNS)))
    coverage[[def$trait]] <- rbindlist(covered)[, trait := def$trait]
    logs[[def$trait]] <- ruled$log[, trait := def$trait]
  }
  list(rules_log = rbindlist(logs[traits$trait]),
       coverage = setcolorder(rbindlist(coverage[traits$trait]), "trait"),
       half_sibs = related$half_sibs)
}

# The whole cohort table and relatives_n table in memory, for the tests and the self-test:
# list(cohort, relatives_n, rules_log, coverage, half_sibs). The cohort step writes the parts
# as they come instead (run_cohort).
build_cohort <- function(inputs) {
  parts <- list()
  counts <- list()
  built <- cohort_parts(inputs, function(part) parts[[length(parts) + 1L]] <<- part,
                        function(d) counts[[length(counts) + 1L]] <<- d)
  c(list(cohort = rbindlist(parts), relatives_n = rbindlist(counts)), built)
}

# One row per trait, relationship and stratum: probands, their outcomes, and their
# relatives.
cohort_summary <- function(cohort, stratify) {
  cohort[, .(probands = .N,
             cases = sum(trait_status == 1L),
             competing = sum(trait_status == 2L),
             censored = sum(trait_status == 0L),
             with_relatives = sum(relatives_n > 0),
             with_affected_relatives = sum(relatives_n_trait > 0),
             relatives = sum(relatives_n),
             affected_relatives = sum(relatives_n_trait)),
         keyby = c("trait", "relatives_kind", stratify)]
}

run_cohort <- function(study_path, out, dir) {
  inputs <- readRDS(file.path(step_dir(out, "check"), "inputs.rds"))
  stratify <- inputs$study$stratify
  path <- file.path(dir, "cohort.tsv")
  counts_path <- file.path(dir, "relatives_n.tsv")
  summaries <- list()
  traits_written <- 0L
  built <- cohort_parts(inputs, function(part) {
    fwrite(strata_out(part, stratify), path, sep = "\t", na = "NA", quote = FALSE,
           append = length(summaries) > 0)
    summaries[[length(summaries) + 1L]] <<- cohort_summary(part, stratum_columns(stratify))
  }, function(d) {
    fwrite(strata_out(d, stratify), counts_path, sep = "\t", na = "NA", quote = FALSE,
           append = traits_written > 0)
    traits_written <<- traits_written + 1L
  })
  summary <- strata_out(rbindlist(summaries), stratify)
  empty <- setdiff(unique(c(inputs$analyses$trait, inputs$analyses$relatives_trait)),
                   unique(summary$trait))
  fwrite(built$rules_log, file.path(dir, "rules.tsv"), sep = "\t")
  fwrite(built$coverage, file.path(dir, "relatives_coverage.tsv"), sep = "\t", na = "NA",
         quote = FALSE)
  fwrite(built$half_sibs, file.path(dir, "half_sib_pairs.tsv"), sep = "\t")
  if (length(empty) > 0) {
    unlink(c(path, counts_path))
    findings <- finding("trait_no_probands", "no probands are left after the trait's rules",
                        examples = empty, count = length(empty))
    write_findings(findings, file.path(dir, "findings.tsv"))
    cat(paste0("  ", format_findings(findings), "\n"), sep = "")
    return(FALSE)
  }
  fwrite(summary, file.path(dir, "cohort_summary.tsv"), sep = "\t", na = "NA")
  cat(sprintf("cohort: %d rows, %d traits x %d relationships; rules changed %d people\n",
              sum(summary$probands), uniqueN(summary$trait), uniqueN(summary$relatives_kind),
              sum(built$rules_log$people)))
  lost <- built$coverage[, .(pairs = sum(pairs), lost = sum(relative_no_trait_row)),
                         by = relationship]
  cat(sprintf(paste("cohort: relatives with no row in the trait's file, by relationship over",
                    "all traits: %s (by trait and birth decade in %s)\n"),
              paste(sprintf("%s %d of %d", lost$relationship, lost$lost, lost$pairs),
                    collapse = ", "),
              file.path(dir, "relatives_coverage.tsv")))
  half <- built$half_sibs
  if (nrow(half) > 0) {
    cat(sprintf("cohort: half-sib pairs with half_sibs_need_both_parents %s: %s (in %s)\n",
                tolower(inputs$study$half_sibs_need_both_parents),
                paste(sprintf("%s %d kept, %d dropped", half$relationship, half$pairs_kept,
                              half$pairs_dropped), collapse = "; "),
                file.path(dir, "half_sib_pairs.tsv")))
  }
  TRUE
}
