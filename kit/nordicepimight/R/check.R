# Step 1, check: reads every input, runs every check whose inputs are usable, and writes
# 1_check/findings.tsv, 1_check/run.yaml and, when nothing stops the run,
# 1_check/inputs.rds, the parsed inputs the later steps read, and
# 1_check/pedigree_coverage.tsv.

# `validate` runs pedsum on the pedigree file; tests that are not about the pedigree pass a
# stub that reads the file as pedsum would write it.
check_inputs <- function(study_path, dir, validate = validate_pedigree) {
  s <- read_study(study_path)
  study <- s$study
  if (is.null(study)) {
    return(list(findings = s$findings, inputs = NULL, study = NULL))
  }
  traits <- if (!is.null(study$traits)) read_traits(study$traits, study$data_folder)
  analyses <- if (!is.null(study$analyses)) {
    read_analyses(study$analyses, traits$table, study$max_degree)
  }
  windows <- if (!is.null(study$relative_windows)) {
    read_relative_windows(study$relative_windows, traits$table)
  }
  pedsum <- if (!is.null(study$pedigree_path)) {
    validate(study$pedigree_path, file.path(dir, "pedsum"), study$threads,
             study$multiple_birth_column)
  }
  ped <- if (!is.null(pedsum$pedigree)) {
    prepare_pedigree(pedsum$pedigree, study$stratify %||% character(), study$birth_year_bin,
                     study$pedigree_path)
  }
  files <- unique(stats::na.omit(as.character(traits$table$file_path)))
  files <- files[file.exists(files)]
  trait_files <- if (length(files) > 0) {
    read_trait_files(files, ped$pedigree, study$study_end, study$stratify %||% character(),
                     study$pedigree_path)
  }
  mismatches <- pin_mismatches()
  pins <- flag(rep(TRUE, length(mismatches)), "pins_mismatch",
               "the installed package differs from its pin", examples = mismatches)

  population <- if (!is.null(trait_files) && !is.null(traits$table) &&
                      !is.null(analyses$table) &&
                      !has_stop(collect(traits$findings, analyses$findings))) {
    population_findings(analyses$table, traits$table, trait_files$data)
  }
  findings <- collect(s$findings, traits$findings, analyses$findings, windows$findings,
                      pedsum$findings, ped$findings, trait_files$findings, population, pins)
  inputs <- if (!has_stop(findings)) {
    list(study = study, traits = traits$table, analyses = analyses$table,
         relative_windows = windows$table, pedigree = ped$pedigree,
         trait_data = trait_files$data,
         population = trait_files$population)
  }
  list(findings = findings, inputs = inputs, study = study)
}

input_files <- function(study_path) {
  study <- read_study(study_path)$study
  traits <- if (!is.null(study$traits)) read_traits(study$traits, study$data_folder)$table
  trait_files <- unique(stats::na.omit(as.character(traits$file_path)))
  paths <- c(site = study$path, plan_files(study), pedigree = study$pedigree_path,
             stats::setNames(trait_files, make.unique(basename(trait_files))))
  paths[file.exists(paths)]
}

# In the image, a missing file is most often in a folder the image can't see. The hint says
# what the kit sees of each missing path and how to show the image the run's `folders`
# (run_folders) and those of the missing trait files, which the plan may put outside the
# data folder. A trait with no file given is a plan error, not a missing file, and a path
# that exists but is the wrong kind (a file for a folder) needs no mount.
missing_file_hint <- function(findings, folders = NULL, image = in_image()) {
  split <- function(keep) unlist(strsplit(findings$examples[keep], "; ", fixed = TRUE))
  site <- findings$code == "file_missing"
  trait <- findings$code == "trait_file_missing" & findings$message == "trait file not found"
  paths <- c(split(site), split(trait))
  if (!image || !any(site | trait) || (length(paths) > 0 && all(file.exists(paths)))) {
    return(character())
  }
  seen <- lapply(paths, explain_missing)
  more <- c(dirname(vapply(split(trait), full_path, "")), unlist(lapply(seen, attr, "folder")))
  paste0("check: ", c(unique(unlist(seen)), bind_hint(outermost(c(folders, more)))), "\n")
}

plan_files <- function(study) {
  c(plan = study$plan_path, traits = study$traits, analyses = study$analyses,
    relative_windows = study$relative_windows)
}

# One checksum for the whole plan, the same at every site that runs the same plan; NULL
# when the plan file was not found. Each file is hashed with \n line ends, so a CRLF copy
# (a Windows checkout, a ZIP download, an editor's save) gives the same checksum.
plan_checksum <- function(study) {
  if (is.null(study$plan_path)) {
    return(NULL)
  }
  files <- plan_files(study)
  # One "name md5" line per file, each ended by \n, as writeLines() wrote it on Linux.
  lines <- paste0(names(files), " ", vapply(files, md5_lf, ""), "\n", collapse = "")
  md5_lf(lines, text = TRUE)
}

# The md5 of a file's bytes, or of `text`, with each \r\n read as \n.
md5_lf <- function(path, text = FALSE) {
  bytes <- if (text) charToRaw(path) else readBin(path, raw(), file.size(path))
  cr <- which(bytes == as.raw(13L))
  crlf <- cr[cr < length(bytes) & bytes[cr + 1L] == as.raw(10L)]
  if (length(crlf) > 0) bytes <- bytes[-crlf]
  plain <- tempfile()
  on.exit(unlink(plain))
  writeBin(bytes, plain)
  unname(tools::md5sum(plain))
}

# The inputs that differ from what the check step recorded, matched by name (site, plan,
# pedigree, each trait file): `changed` holds the paths of those whose content differs or
# that check did not read, `gone` the recorded paths of those not found now. The path may
# differ: the same bytes in another folder, or under another mount, are the same input.
changed_inputs <- function(study_path, out) {
  recorded <- yaml::read_yaml(file.path(step_dir(out, "check"), "run.yaml"))$inputs
  was <- vapply(recorded, `[[`, "", "md5")
  now <- input_files(study_path)
  md5 <- stats::setNames(unname(tools::md5sum(now)), names(now))
  both <- intersect(names(now), names(was))
  # md5sum gives NA for a file that can't be read.
  changed <- c(setdiff(names(now), names(was)),
               both[is.na(md5[both]) | md5[both] != was[both]])
  list(changed = now[changed],
       gone = vapply(recorded[setdiff(names(was), names(now))], `[[`, "", "path"))
}

# Pedigree people per birth decade: how many have a trait-file row (are in the study
# population) and how many do not. Those without one can link relatives but never count
# as one (#1).
pedigree_coverage <- function(pedigree, population) {
  in_population <- pedigree$id %chin% population
  pedigree[, .(people = .N, trait_row = sum(in_population[.I]),
               no_trait_row = sum(!in_population[.I])),
           keyby = .(birth_decade = data.table::year(birth_date) %/% 10L * 10L)]
}

# The ids in each trait's file, by trait; NULL for a trait whose file was not read.
trait_ids <- function(traits, trait_data) {
  ids <- lapply(traits$file_path, function(f) if (is.na(f)) NULL else trait_data[[f]]$id)
  stats::setNames(ids, traits$trait)
}

# WARNs for what trait files with different people do to the plan: an rg pair whose relatives
# trait's file has people the index trait's file lacks (EPIMIGHT's cross CIF takes them in
# with no status, rwaples/epimight#13), and a trait2 rule that can't see the trait2 onsets of
# probands missing from trait2's file (trait2_flags keeps them).
population_findings <- function(analyses, traits, trait_data) {
  pairs <- rg_population(analyses, traits, trait_data)
  leak <- pairs[relatives_trait_only > 0]
  rg <- flag(rep(TRUE, nrow(leak)), "rg_population_differs",
             paste("rg is biased until EPIMIGHT is fixed (rwaples/epimight#13): its cross CIF",
                   "counts people in the relatives trait's file but not the index trait's,",
                   "with no status"),
             examples = sprintf("%s with %s: %d people", leak$trait, leak$relatives_trait,
                                leak$relatives_trait_only),
             severity = "WARN")
  ids <- trait_ids(traits, trait_data)
  ruled <- traits[exclude_trait2 != "none" & trait2 %chin% names(ids)]
  missing <- vapply(seq_len(nrow(ruled)), function(k) {
    sum(!(ids[[ruled$trait[k]]] %chin% ids[[ruled$trait2[k]]]))
  }, integer(1))
  ruled <- ruled[missing > 0]
  missing <- missing[missing > 0]
  trait2 <- flag(rep(TRUE, nrow(ruled)), "trait2_rows_missing",
                 paste("the trait2 rule can't see trait2 onsets of people missing from trait2's",
                       "file, and keeps them"),
                 examples = sprintf("%s: %d of %d not in %s's file", ruled$trait, missing,
                                    lengths(ids[ruled$trait]), ruled$trait2),
                 severity = "WARN")
  collect(rg, trait2)
}

# One row per trait file: the traits it serves, its people and their status, and how many
# of the study population it lacks.
trait_population <- function(inputs) {
  files <- names(inputs$trait_data)
  rbindlist(lapply(files, function(f) {
    d <- inputs$trait_data[[f]]
    data.table(file = basename(f),
               traits = paste(inputs$traits[file_path == f, trait], collapse = ","),
               people = nrow(d), cases = sum(d$status == 1L), competing = sum(d$status == 2L),
               censored = sum(d$status == 0L),
               missing = length(inputs$population) - nrow(d))
  }))
}

# One row per rg pair of the plan whose two files were read: the people in each trait's
# file and in both. Those only in the relatives trait's file enter EPIMIGHT's cross CIF with
# no status (rwaples/epimight#13).
rg_population <- function(analyses, traits, trait_data) {
  ids <- trait_ids(traits, trait_data)
  pairs <- unique(analyses[analysis == "rg", .(trait, relatives_trait)])
  pairs <- pairs[!vapply(ids[trait], is.null, NA) & !vapply(ids[relatives_trait], is.null, NA)]
  a <- ids[pairs$trait]
  b <- ids[pairs$relatives_trait]
  both <- mapply(function(x, y) sum(y %chin% x), a, b, USE.NAMES = FALSE)
  pairs[, `:=`(trait_people = lengths(a), relatives_trait_people = lengths(b),
               both = as.integer(both))]
  pairs[, relatives_trait_only := relatives_trait_people - both][]
}

run_check <- function(study_path, out, dir, validate = validate_pedigree) {
  result <- check_inputs(study_path, dir, validate)
  findings <- result$findings
  write_findings(findings, file.path(dir, "findings.tsv"))
  files <- input_files(study_path)
  yaml::write_yaml(list(
    step = "check",
    site = result$study$site,
    plan_checksum = plan_checksum(result$study),
    finished = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    stopped = has_stop(findings),
    stops = sum(findings$severity == "STOP"),
    warnings = sum(findings$severity == "WARN"),
    inputs = lapply(files, function(p) list(path = unname(p), md5 = unname(tools::md5sum(p)))),
    kit = kit_source(),
    installed = installed_sources(),
    r_version = R.version.string
  ), file.path(dir, "run.yaml"))
  cat(paste0("  ", format_findings(findings), "\n"), sep = "")
  if (has_stop(findings)) {
    cat(sprintf("check: %d stop(s); fix them and rerun. Details in %s\n",
                sum(findings$severity == "STOP"), file.path(dir, "findings.tsv")))
    cat(missing_file_hint(findings, run_folders(study_path, out)), sep = "")
    return(FALSE)
  }
  saveRDS(result$inputs, file.path(dir, "inputs.rds"))
  sets <- result$inputs$pedigree[!is.na(multiple_birth_set)]
  coverage <- pedigree_coverage(result$inputs$pedigree, result$inputs$population)
  fwrite(coverage, file.path(dir, "pedigree_coverage.tsv"), sep = "\t", na = "NA")
  cat(sprintf(paste("check: passed with %d warning(s); %d people in the study population;",
                    "%d multiple-birth sets of %d people\n"),
              sum(findings$severity == "WARN"), length(result$inputs$population),
              uniqueN(sets$multiple_birth_set), nrow(sets)))
  cat(sprintf("check: %d of %d pedigree people have no trait row, by birth decade in %s\n",
              sum(coverage$no_trait_row), sum(coverage$people),
              file.path(dir, "pedigree_coverage.tsv")))
  per_file <- trait_population(result$inputs)
  fwrite(per_file, file.path(dir, "trait_population.tsv"), sep = "\t")
  cat(sprintf("check: people per trait file (cases), in %s: %s\n",
              file.path(dir, "trait_population.tsv"),
              paste(sprintf("%s %d (%d)", per_file$traits, per_file$people, per_file$cases),
                    collapse = ", ")))
  per_pair <- with(result$inputs, rg_population(analyses, traits, trait_data))
  fwrite(per_pair, file.path(dir, "rg_population.tsv"), sep = "\t")
  if (nrow(per_pair) > 0) {
    cat(sprintf(paste("check: %d of %d rg pairs have people only in the relatives trait's",
                      "file, up to %d, in %s\n"),
                sum(per_pair$relatives_trait_only > 0), nrow(per_pair),
                max(per_pair$relatives_trait_only), file.path(dir, "rg_population.tsv")))
  }
  TRUE
}
