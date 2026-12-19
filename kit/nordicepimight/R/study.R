# A run reads two files. The site file (local/<site>.yaml, one per country) says where that
# site's pedigree and trait files are and when its follow-up ends; it names the plan file
# (plan/initial.yaml), which is the same at every site: the traits, the analyses and the
# shared settings. Relative paths are resolved from the folder of the file that names
# them; the trait files from the site's data folder.

SITE_REQUIRED <- c("site", "plan", "data_folder", "pedigree_path", "study_end")
SITE_DEFAULTS <- list(threads = 1L, epimight_runs = 4L, multiple_birth_column = NULL)
PLAN_REQUIRED <- c("traits", "analyses", "stratify")
PLAN_DEFAULTS <- list(relative_windows = NULL, birth_year_bin = 1L, max_degree = 3L,
                      export_min_count = 5L, half_sibs_need_both_parents = TRUE)
LIMITS <- list(threads = c(1, 1024), epimight_runs = c(1, 1024), birth_year_bin = c(1, 200),
               max_degree = c(1, 5), export_min_count = c(1, 100))

# A whole number in [lo, hi], or NA.
as_whole <- function(x, lo, hi = Inf) {
  if (length(x) != 1 || !is.numeric(x) || is.na(x) || x != round(x) || x < lo || x > hi) {
    return(NA_integer_)
  }
  as.integer(x)
}

# `value` as given when absolute, else relative to `root`.
resolve_path <- function(root, value) {
  absolute <- !is.na(value) & grepl("^(/|~|[A-Za-z]:[/\\\\])", value)
  ifelse(absolute, path.expand(value), file.path(root, value))
}

# A date written YYYY-MM-DD, or NA.
as_date <- function(x) {
  x <- as.character(x)
  ok <- !is.na(x) & grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", x)
  out <- rep(data.table::as.IDate(NA), length(x))
  out[ok] <- data.table::as.IDate(x[ok], format = "%Y-%m-%d")
  out
}

# Reads one YAML config with `required` keys and `defaults`. Returns list(values, findings);
# values is NULL when the file cannot be read.
read_config <- function(path, required, defaults) {
  raw <- tryCatch(yaml::read_yaml(path), error = function(e) e)
  if (inherits(raw, "error") || !is.list(raw) || is.null(names(raw))) {
    msg <- if (inherits(raw, "error")) conditionMessage(raw) else "not a YAML mapping"
    return(list(values = NULL, findings = finding("config_unreadable", msg, path)))
  }
  known <- c(required, names(defaults))
  findings <- collect(
    flag(!(names(raw) %in% known), "config_unknown_key",
         sprintf("unknown key; the keys are %s", paste(known, collapse = ", ")), path, names(raw)),
    flag(!(required %in% names(raw)), "config_missing_key", "required key missing", path,
         required)
  )
  list(values = utils::modifyList(defaults, raw[intersect(names(raw), known)]),
       findings = findings, raw = raw)
}

# Why an image can't have the path `value`: it starts with a Windows drive letter (the
# images run Linux; issue 17), or with `~` under Docker, where the home folder is the
# image's /tmp. NULL for a path it can have, and from a checkout.
image_path_problem <- function(value, image = in_image(), runtime = container_runtime(),
                               mounts = mount_points()) {
  if (!image) {
    return(NULL)
  }
  if (grepl("^[A-Za-z]:[/\\\\]", value)) {
    return("is a Windows path, and the image runs Linux; mount the folder and give its path there")
  }
  # ~ is the container's HOME, /tmp unless the run sets HOME to a mounted folder.
  home_mounted <- !is.null(mounts) && on_mount(path.expand("~"), mounts)
  if (startsWith(value, "~") && runtime == "docker" && !home_mounted) {
    return("starts with ~, which is not your home folder in the Docker image; give the full path")
  }
  NULL
}

# `values[[key]]` as an existing path resolved from `root`, or NULL with a finding.
config_path <- function(values, key, root, source, folder = FALSE) {
  value <- values[[key]]
  if (is.null(value)) {
    return(list(path = NULL, findings = NULL))
  }
  if (!is.character(value) || length(value) != 1) {
    return(list(path = NULL, findings = finding("config_value_invalid",
                                                paste(key, "must be one path"), source, key)))
  }
  problem <- image_path_problem(value)
  if (!is.null(problem)) {
    return(list(path = NULL, findings = finding("path_not_in_image", paste(key, problem),
                                                source, value)))
  }
  path <- resolve_path(root, value)
  exists <- if (folder) dir.exists(path) else file.exists(path) && !dir.exists(path)
  if (!exists) {
    what <- if (folder) "folder" else "file"
    missing <- finding("file_missing", sprintf("%s %s not found", key, what), source, path)
    return(list(path = NULL, findings = missing))
  }
  list(path = normalizePath(path), findings = NULL)
}

# Each of `keys` in `values` as an existing path resolved from `root`: list(paths, findings).
config_paths <- function(values, keys, root, source, folder = FALSE) {
  found <- lapply(stats::setNames(nm = keys), config_path, values = values, root = root,
                  source = source, folder = folder)
  list(paths = lapply(found, `[[`, "path"), findings = lapply(found, `[[`, "findings"))
}

stratify_finding <- function(stratify, source) {
  s <- stratify
  ok <- is.character(s) && length(s) > 0 && !anyNA(s) && all(s != "") && !anyDuplicated(s)
  if (!ok) {
    return(finding("stratify_invalid",
                   "stratify must list one or more distinct pedigree columns (or birth_year)",
                   source, format(s)))
  }
  # The kit's own columns in the tables that also carry the stratify columns: a stratify
  # column of the same name would be read as the kit's, or the kit's as it. And NA, which the
  # kit's .tsv files read back as a missing value: fread names that column V1, V2, ...
  kit_columns <- c(COHORT_COLUMNS, RELATIVES_N_COLUMNS, SUMMARY_COUNTS, h2_columns(NULL),
                   rg_columns(NULL), cif_columns(NULL), "NA")
  flag(s %chin% kit_columns, "stratify_invalid",
       "a stratify column is named NA or like a column of the kit's own tables; rename it",
       source, s)
}

# The stratify columns go by stratum_1, stratum_2, ... in memory, in inputs.rds and in
# results.rds; they have the plan's names only in what a person reads: the .tsv files,
# tables.rds and the report. A data.table, dplyr or ggplot2 expression reads a column in
# place of any variable of the same name, and a plan may name its columns anything: one
# named `rel` would set every proband's relationship in the cohort step to its own value.
stratum_columns <- function(stratify) sprintf("stratum_%d", seq_along(stratify))

# `d`, as read from a .tsv, with its stratify columns renamed for memory (by reference).
strata_in <- function(d, stratify) setnames(d, stratify, stratum_columns(stratify))

# A copy of `d` with the plan's names on its stratify columns, for a .tsv or the report.
strata_out <- function(d, stratify) setnames(copy(d), stratum_columns(stratify), stratify)

# Reads the site file and the plan it names. Returns list(study, findings); study is NULL when
# the site file cannot be read.
read_study <- function(path) {
  site <- read_config(path, SITE_REQUIRED, SITE_DEFAULTS)
  if (is.null(site$values)) {
    return(list(study = NULL, findings = site$findings))
  }
  study <- site$values
  study$path <- normalizePath(path)
  folders <- config_paths(site$values, "data_folder", dirname(study$path), path, folder = TRUE)
  files <- config_paths(site$values, c("plan", "pedigree_path"), dirname(study$path), path)
  findings <- list(site$findings, folders$findings, files$findings)
  study$data_folder <- folders$paths$data_folder
  study$pedigree_path <- files$paths$pedigree_path
  study$plan_path <- files$paths$plan
  study$plan <- NULL
  if (!is.null(study$plan_path)) {
    plan <- read_config(study$plan_path, PLAN_REQUIRED, PLAN_DEFAULTS)
    findings <- c(findings, list(plan$findings))
    if (!is.null(plan$values)) {
      tables <- config_paths(plan$values, c("traits", "analyses", "relative_windows"),
                             dirname(study$plan_path), study$plan_path)
      findings <- c(findings, tables$findings)
      plan$values[names(tables$paths)] <- tables$paths
      study <- utils::modifyList(study, plan$values, keep.null = TRUE)
      bad <- if ("stratify" %in% names(plan$raw)) {
        stratify_finding(plan$raw$stratify, study$plan_path)
      }
      if (!is.null(bad)) study$stratify <- NULL
      findings <- c(findings, list(bad))
    }
  }
  if ("study_end" %in% names(site$raw)) {
    study$study_end <- as_date(site$raw$study_end)
    if (length(site$raw$study_end) != 1 || is.na(study$study_end)) {
      bad <- finding("study_end_invalid", "study_end must be one date, YYYY-MM-DD", path,
                     format(site$raw$study_end))
      findings <- c(findings, list(bad))
      study$study_end <- NULL
    }
  }
  if (!is.character(study$site) || length(study$site) != 1 || !nzchar(study$site)) {
    findings <- c(findings, list(finding("config_value_invalid", "site must be a name", path,
                                         format(study$site))))
  }
  births <- study$multiple_birth_column
  if (!is.null(births) && (!is.character(births) || length(births) != 1 || !nzchar(births))) {
    findings <- c(findings, list(finding("config_value_invalid",
                                         "multiple_birth_column must be one column name", path,
                                         format(births))))
    study$multiple_birth_column <- NULL
  }
  defaults <- c(SITE_DEFAULTS, PLAN_DEFAULTS)
  for (key in names(LIMITS)) {
    lo <- LIMITS[[key]][1]
    hi <- LIMITS[[key]][2]
    value <- as_whole(study[[key]] %||% defaults[[key]], lo, hi)
    if (is.na(value)) {
      source <- if (key %in% names(SITE_DEFAULTS)) path else study$plan_path
      bad <- finding("config_value_invalid",
                     sprintf("%s must be a whole number from %s to %s", key, lo, hi), source,
                     sprintf("%s: %s", key, format(study[[key]])))
      findings <- c(findings, list(bad))
      value <- defaults[[key]]
    }
    study[[key]] <- value
  }
  rule <- study$half_sibs_need_both_parents %||% defaults$half_sibs_need_both_parents
  if (!isTRUE(rule) && !isFALSE(rule)) {
    bad <- finding("config_value_invalid", "half_sibs_need_both_parents must be true or false",
                   study$plan_path, sprintf("half_sibs_need_both_parents: %s", format(rule)))
    findings <- c(findings, list(bad))
    rule <- defaults$half_sibs_need_both_parents
  }
  study$half_sibs_need_both_parents <- rule
  list(study = study, findings = collect(findings))
}
