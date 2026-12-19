test_that("the fixture study passes with only the few-cases warning", {
  result <- check_fixture(pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  expect_equal(unique(codes(result, "WARN")), "few_cases")
  expect_setequal(result$inputs$population, paste0("c", 1:6))
  expect_equal(result$inputs$pedigree[id == "c1", c(mother, father)], c("p2", "p1"))
  expect_equal(result$inputs$pedigree[id == "c1", birth_year], 1950L)
})

set_rows <- function(dt, i, ...) {
  dt <- copy(dt)
  values <- list(...)
  for (col in names(values)) {
    if (!(col %in% names(dt))) set(dt, j = col, value = NA_character_)
    set(dt, i = as.integer(i), j = col, value = values[[col]])
  }
  dt
}
with_trait2 <- function(s, ...) {
  s$traits <- set_rows(s$traits, 1, ...)
  s
}
with_windows <- function(s, windows) {
  s$plan$relative_windows <- "relative_windows.tsv"
  s$relative_windows <- windows
  s
}
with_dates <- function(s, file, first_date) {
  rows <- trait_rows(s$trait_files[[file]], "t1", s$pedigree)
  rows[1, status_date := first_date]
  s$trait_files[[file]] <- rows
  s
}

cases <- list(
  config_unknown_key = function(s) {
    s$site$colour <- "blue"
    s
  },
  config_missing_key = function(s) {
    s$site$study_end <- NULL
    s
  },
  config_value_invalid = function(s) {
    s$site$threads <- 0L
    s
  },
  file_missing = function(s) {
    s$plan$analyses <- "nope.tsv"
    s
  },
  study_end_invalid = function(s) {
    s$site$study_end <- "31/12/2023"
    s
  },
  stratify_invalid = function(s) {
    s$plan$stratify <- list()
    s
  },
  traits_missing_column = function(s) {
    s$traits[, type := NULL]
    s
  },
  traits_unknown_column = function(s) {
    s$traits[, colour := "blue"]
    s
  },
  trait_name_invalid = function(s) {
    s$traits[1, trait := "t 1"]
    s
  },
  trait_duplicate = function(s) {
    s$traits <- rbind(s$traits, s$traits[1])
    s
  },
  trait_type_unknown = function(s) {
    s$traits[1, type := "binary"]
    s
  },
  trait_file_missing = function(s) {
    s$traits[1, file := "nope.tsv"]
    s
  },
  trait_rule_invalid = function(s) with_trait2(s, max_followup = "-3"),
  trait2_missing = function(s) with_trait2(s, exclude_trait2 = "before"),
  trait2_unknown = function(s) with_trait2(s, trait2 = "t9", exclude_trait2 = "any"),
  trait2_self = function(s) with_trait2(s, trait2 = "t1", exclude_trait2 = "before"),
  trait2_competing_needs_before = function(s) {
    with_trait2(s, trait2 = "t2", exclude_trait2 = "after", trait2_action = "competing")
  },
  trait2_unused = function(s) with_trait2(s, trait2 = "t2"),
  analyses_missing_column = function(s) {
    s$analyses[, relationship := NULL]
    s
  },
  analyses_unknown_column = function(s) {
    s$analyses[, colour := "blue"]
    s
  },
  analysis_id_invalid = function(s) {
    s$analyses[1, analysis_id := "h2 t1"]
    s
  },
  analysis_id_duplicate = function(s) {
    s$analyses[2, analysis_id := "h2_t1_FS"]
    s
  },
  analysis_unknown = function(s) {
    s$analyses[1, analysis := "h3"]
    s
  },
  relationship_unknown = function(s) {
    s$analyses[1, relationship := "GP"]
    s
  },
  h2_relatives_trait_differs = function(s) {
    s$analyses[1, relatives_trait := "t2"]
    s
  },
  rg_same_trait = function(s) {
    s$analyses[2, relatives_trait := "t1"]
    s
  },
  analysis_duplicate = function(s) {
    s$analyses <- rbind(s$analyses, s$analyses[1][, analysis_id := "again"])
    s
  },
  max_degree_below_relationship = function(s) {
    s$plan$max_degree <- 2L
    s$analyses[1, relationship := "1C"]
    s
  },
  analysis_trait_unknown = function(s) {
    s$analyses[2, relatives_trait := "t9"]
    s
  },
  relative_windows_trait_unknown = function(s) {
    with_windows(s, data.table(trait = "t9", relationship = "PO", max_followup_relatives = "50"))
  },
  relative_windows_duplicate = function(s) {
    with_windows(s, data.table(trait = "t1", relationship = "PO",
                               max_followup_relatives = c("50", "none")))
  },
  birth_date_missing = function(s) {
    s$trait_files <- lapply(s$trait_files, trait_rows, "t", s$pedigree)
    s$pedigree[id == "c1", birth_date := NA]
    s
  },
  stratify_not_in_pedigree = function(s) {
    s$plan$stratify <- c("birth_year", "region")
    s
  },
  pedigree_invalid = function(s) {
    s$pedigree[id == "p1", birth_date := "1960-01-01"]
    s
  },
  trait_file_missing_column = function(s) {
    s$trait_files$t1.tsv[, status := NULL]
    s
  },
  trait_id_missing = function(s) {
    s$trait_files$t1.tsv <- trait_rows(s$trait_files$t1.tsv, "t1", s$pedigree)[1, id := NA]
    s
  },
  trait_duplicate_id = function(s) {
    s$trait_files$t1.tsv <- rbind(s$trait_files$t1.tsv, s$trait_files$t1.tsv[1])
    s
  },
  trait_file_trait_values = function(s) {
    s$trait_files$t1.tsv[, trait := c("t1", "x", "t1", "t1", "t1", "t1")]
    s
  },
  status_invalid = function(s) {
    s$trait_files$t1.tsv[1, status := 3]
    s
  },
  date_invalid = function(s) with_dates(s, "t1.tsv", first_date = "yesterday"),
  trait_id_not_in_pedigree = function(s) {
    s$trait_files$t1.tsv[1, id := "zz"]
    s
  },
  date_before_birth = function(s) with_dates(s, "t1.tsv", first_date = "1900-01-01"),
  date_after_study_end = function(s) {
    s$trait_files$t1.tsv[6, age := 80]
    s
  },
  code_not_case = function(s) {
    s$trait_files$t1.tsv <- trait_rows(s$trait_files$t1.tsv, "t1", s$pedigree)[2, code := "X01"]
    s
  },
  trait_population_differs = function(s) {
    s$trait_files$t2.tsv <- s$trait_files$t2.tsv[-6]
    s
  },
  stratum_na = function(s) {
    s$plan$stratify <- c("birth_year", "region")
    s$pedigree[, region := ifelse(id == "c1", NA, "north")]
    s
  }
)
trait_rule_cases <- list(
  max_followup_zero = function(s) with_trait2(s, max_followup = "0"),
  min_followup_text = function(s) with_trait2(s, min_followup = "ten"),
  exclude_unknown = function(s) with_trait2(s, trait2 = "t2", exclude_trait2 = "sometimes"),
  window_type_unknown = function(s) {
    with_trait2(s, trait2 = "t2", exclude_trait2 = "before", trait2_window_type = "near")
  },
  filter_relatives_yes = function(s) with_trait2(s, filter_relatives = "yes"),
  window_relatives = function(s) {
    with_windows(s, data.table(trait = "t1", relationship = "PO", max_followup_relatives = "0"))
  }
)

test_that("a stratify column named NA or like a column of the kit's tables stops the check", {
  result <- check_fixture(function(s) {
    s$plan$stratify <- list("birth_year", "cohort", "NA")
    s
  })
  stop <- result$findings[code == "stratify_invalid"]
  expect_equal(stop$severity, "STOP")
  expect_equal(stop$examples, "cohort; NA")
})

test_that("the pedigree keeps the kit's columns, with the stratify columns as stratum_1, ...", {
  result <- check_fixture(function(s) {
    s$plan$stratify <- list("rel", "birth_year", "sex")
    # `col` and `birth_year_bin` are variables of prepare_pedigree's; `col` stratifies nothing.
    s$pedigree[, `:=`(rel = rep(c("a", "b"), 6), col = "x", birth_year_bin = "y")]
    s
  })
  expect_equal(codes(result, "STOP"), character())
  pedigree <- result$inputs$pedigree
  expect_equal(names(pedigree), c(PEDIGREE_COLUMNS, "birth_year", stratum_columns(1:3)))
  expect_equal(pedigree$stratum_1, rep(c("a", "b"), 6))
  expect_equal(pedigree$stratum_2, pedigree$birth_year)
  expect_equal(pedigree[id == "c1", birth_year], 1950L)
  expect_equal(pedigree$stratum_3, pedigree$sex)
})

pedsum_cases <- "pedigree_invalid"
for (code in names(cases)) {
  local({
    expected <- code
    edit <- cases[[code]]
    test_that(paste("a broken input yields", expected), {
      expect_contains(codes(check_fixture(edit, pedsum = expected %in% pedsum_cases)), expected)
    })
  })
}
for (name in names(trait_rule_cases)) {
  local({
    edit <- trait_rule_cases[[name]]
    test_that(paste("trait_rule_invalid:", name), {
      expect_contains(codes(check_fixture(edit), "STOP"), "trait_rule_invalid")
    })
  })
}

test_that("an unreadable site file stops", {
  path <- tempfile(fileext = ".yaml")
  writeLines("pedigree: [", path)
  expect_equal(read_study(path)$findings$code, "config_unreadable")
})

test_that("a stop leaves no inputs for the next step", {
  expect_null(check_fixture(cases$birth_date_missing)$inputs)
})

test_that("rule columns parse with the script's defaults", {
  t <- check_fixture(function(s) {
    s$traits <- set_rows(s$traits, 1, max_followup = "20", trait2 = "t2", exclude_trait2 = "before")
    s$traits <- set_rows(s$traits, 2, max_followup = "30", max_followup_relatives = "none")
    s
  })$inputs$traits
  expect_equal(t$max_followup_relatives, c(20, NA))
  expect_equal(t$trait2_window_type, c("within", "within"))
  expect_equal(t$trait2_action, c("exclude", "exclude"))
  expect_equal(t$exclude_trait2, c("before", "none"))
  expect_equal(t$filter_relatives, c(FALSE, FALSE))
})

test_that("ids are text: 001, 1 and 1.0 are three people", {
  result <- check_fixture(function(s) {
    ids <- c("001", "1", "1.0")
    s$pedigree[id %in% c("c1", "c2", "c3"), id := ids]
    for (f in names(s$trait_files)) s$trait_files[[f]][1:3, id := ids]
    s
  }, pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  expect_setequal(result$inputs$population, c("001", "1", "1.0", "c4", "c5", "c6"))
})

test_that("any repair pedsum would make stops the run", {
  external <- check_fixture(function(s) {
    s$pedigree[id == "c4", father := "X9"]
    s
  }, pedsum = TRUE)
  expect_equal(codes(external, "STOP"), "pedigree_invalid")
  expect_match(external$findings[code == "pedigree_invalid", examples], "X9")
  sex <- check_fixture(function(s) {
    s$pedigree[id == "p1", sex := 2]
    s
  }, pedsum = TRUE)
  expect_equal(codes(sex, "STOP"), "pedigree_invalid")
})

test_that("a code on a competing-event row stops", {
  result <- check_fixture(function(s) {
    rows <- trait_rows(s$trait_files$t1.tsv, "t1", s$pedigree)
    stopifnot(rows$status[3] == 2)
    s$trait_files$t1.tsv <- rows[3, code := "X01"]
    s
  })
  expect_contains(codes(result, "STOP"), "code_not_case")
})

test_that("age is the days from birth to status_date over 365.25", {
  path <- tempfile(fileext = ".tsv")
  fwrite(data.table(id = "P1", trait = "MDD", status = 1, status_date = "2012-06-01"), path,
         sep = "\t")
  pedigree <- data.table(id = "P1", birth_date = as.IDate("1990-03-15"))
  out <- read_trait_file(path, pedigree, as.IDate("2023-12-31"))
  expect_equal(out$data$age, 8114 / 365.25)
})

test_that("trait files without a code column pass", {
  result <- check_fixture(function(s) {
    s$trait_files <- lapply(s$trait_files, function(rows) {
      trait_rows(rows, "t", s$pedigree)[, code := NULL]
    })
    s
  })
  expect_equal(codes(result, "STOP"), character())
})

test_that("a founder pedsum added, with no birth date or trait row, passes", {
  result <- check_fixture(function(s) {
    s$trait_files <- lapply(s$trait_files, trait_rows, "t", s$pedigree)
    s$pedigree[id == "c4", father := "X9"]
    s$pedigree <- rbind(data.table(id = "X9", mother = NA, father = NA, sex = 1,
                                   birth_date = NA), s$pedigree)
    s
  }, pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  expect_equal(result$inputs$pedigree[id == "c4", father], "X9")
})

# Each of these the kit once checked itself; pedsum now finds them (ADR 0005).
pedsum_stops <- list(
  sex_column_missing = function(s) {
    s$pedigree[, sex := NULL]
    s
  },
  birth_date_not_iso = function(s) {
    s$pedigree[id == "p4", birth_date := "1927/01/01"]
    s
  },
  birth_year_differs = function(s) {
    s$pedigree[, birth_year := substr(birth_date, 1, 4)][id == "c1", birth_year := "1949"]
    s
  },
  child_born_before_parent = function(s) {
    s$pedigree[id == "c1", birth_date := "1920-01-01"]
    s
  },
  multiple_birth_column_missing = function(s) {
    s$site$multiple_birth_column <- "delivery"
    s
  },
  multiple_birth_of_cousins = function(s) {
    s$site$multiple_birth_column <- "delivery"
    s$pedigree[, delivery := fifelse(id %in% c("c1", "c4"), "D1", NA_character_)]
    s
  }
)
for (name in names(pedsum_stops)) {
  local({
    edit <- pedsum_stops[[name]]
    test_that(paste("pedsum stops a pedigree with", name), {
      expect_contains(codes(check_fixture(edit, pedsum = TRUE), "STOP"), "pedigree_invalid")
    })
  })
}

test_that("pedsum reads the site's file: its missing-parent tokens and birth_year", {
  result <- check_fixture(function(s) {
    s$pedigree[, `:=`(mother = fcoalesce(mother, "."), father = fcoalesce(father, "NULL"))]
    s$pedigree[, birth_year := substr(birth_date, 1, 4)]
    s
  }, pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  expect_true(all(is.na(result$inputs$pedigree[id == "gp1", c(mother, father)])))
  expect_equal(result$inputs$pedigree[id == "c1", birth_year], 1950L)
})

test_that("the site's own multiple-birth column replaces sets found from birth dates", {
  result <- check_fixture(function(s) {
    s$site$multiple_birth_column <- "delivery"
    s$pedigree[, delivery := fifelse(id %in% c("c4", "c5"), "D1", NA_character_)]
    # Within pedsum's 7 days for a register set, but more than the 1 day that would make
    # c4 and c5 a set by birth date: only the column can.
    s$pedigree[id == "c4", birth_date := "1951-05-01"]
    s$pedigree[id == "c5", birth_date := "1951-05-05"]
    s$pedigree[id %in% c("c1", "c2"), birth_date := "1950-02-01"]
    # Same-sex pairs, so that only the sets decide which leave FS.
    s$pedigree[id %in% c("c2", "c5"), sex := c(1, 2)]
    s
  }, pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  sets <- result$inputs$pedigree[!is.na(multiple_birth_set)]
  expect_setequal(sets$id, c("c4", "c5"))
  fs <- build_cohort(result$inputs)$cohort[trait == "t1" & relatives_kind == "FS"]
  expect_equal(fs[order(person_id), relatives_n], c(2L, 2L, 2L, 1L, 1L, 2L))
})

test_that("pedsum's own set numbers become multiple_birth_set, whatever the register wrote", {
  result <- check_fixture(function(s) {
    s$site$multiple_birth_column <- "delivery"
    s$pedigree[, delivery := "."][id == "c4", delivery := "D7"][id == "c5", delivery := "D7 "]
    s$pedigree[id %in% c("c4", "c5"), birth_date := "1951-05-01"]
    s
  }, pedsum = TRUE)
  expect_equal(codes(result, "STOP"), character())
  pedigree <- result$inputs$pedigree
  expect_equal(sum(names(pedigree) == "multiple_birth_set"), 1L)
  expect_setequal(pedigree[!is.na(multiple_birth_set), id], c("c4", "c5"))
  expect_equal(uniqueN(pedigree[!is.na(multiple_birth_set), multiple_birth_set]), 1L)
})

# Step 0's pedsum run gives a code such as 9999 a founder row, so the kit sees it as a mother.
test_that("a code for an unknown parent, with many children, stops the run", {
  result <- check_fixture(function(s) {
    code <- data.table(id = "9999", mother = NA_character_, father = NA_character_, sex = 2,
                       birth_date = NA_character_)
    kids <- data.table(id = paste0("k", 1:21), mother = "9999", father = NA_character_,
                       sex = 1, birth_date = sprintf("1960-01-%02d", 1:21))
    s$pedigree <- rbind(s$pedigree, code, kids)
    s
  }, pedsum = TRUE)
  expect_contains(codes(result, "STOP"), "pedigree_invalid")
  expect_match(result$findings[code == "pedigree_invalid", message], "parent_child_count")
})

test_that("a pedigree path with a space reaches pedsum whole", {
  path <- write_fixture()
  spaced <- file.path(dirname(dirname(path)), paste(basename(dirname(path)), "site data"))
  file.rename(dirname(path), spaced)
  result <- check_inputs(file.path(spaced, "site.yaml"), file.path(spaced, "out"))
  expect_equal(codes(result, "STOP"), character())
})

test_that("a trait file that cannot be read stops", {
  path <- write_fixture()
  root <- dirname(path)
  dir.create(file.path(root, "data", "folder"))
  traits <- fread(file.path(root, "plan", "traits.tsv"))
  traits[1, file := "folder"]
  fwrite(traits, file.path(root, "plan", "traits.tsv"), sep = "\t")
  result <- check_inputs(path, file.path(root, "out"), validate = skip_pedsum)
  expect_contains(codes(result), "trait_file_unreadable")
})

test_that("a missing data folder, plan or pedigree is file_missing", {
  for (key in c("data_folder", "plan", "pedigree_path")) {
    result <- check_fixture(function(s) {
      s$site[[key]] <- "nope"
      s
    })
    expect_contains(codes(result, "STOP"), "file_missing")
  }
  result <- check_fixture(function(s) {
    s$site$data_folder <- "nope"
    s
  })
  expect_false("trait_file_missing" %in% codes(result))
})

test_that("the check step prints a missing plan as a stop instead of failing", {
  path <- write_fixture(function(s) {
    s$site$plan <- "nope"
    s
  })
  out <- tempfile("out")
  printed <- capture.output(ok <- run_check(path, out, begin_step(out, "check"), skip_pedsum))
  expect_false(ok)
  expect_match(printed, "plan file not found", all = FALSE)
})

test_that("trait files with different people warn and report their counts", {
  path <- write_fixture(function(s) {
    s$trait_files$t1.tsv <- s$trait_files$t1.tsv[id != "c6"]
    s
  })
  out <- tempfile("out")
  dir <- begin_step(out, "check")
  printed <- capture.output(ok <- run_check(path, out, dir, skip_pedsum))
  expect_true(ok)
  findings <- fread(file.path(dir, "findings.tsv"))
  expect_equal(findings[code == "trait_population_differs", severity], "WARN")
  expect_equal(findings[code == "rg_population_differs", .(severity, examples)],
               data.table(severity = "WARN", examples = "t1 with t2: 1 people"))
  per_file <- fread(file.path(dir, "trait_population.tsv"))
  expect_equal(per_file[, .(file, traits, people, cases, competing, censored, missing)],
               data.table(file = c("t1.tsv", "t2.tsv"), traits = c("t1", "t2"),
                          people = c(5L, 6L), cases = c(2L, 2L), competing = c(1L, 0L),
                          censored = c(2L, 4L), missing = c(1L, 0L)))
  per_pair <- fread(file.path(dir, "rg_population.tsv"))
  expect_equal(per_pair,
               data.table(trait = "t1", relatives_trait = "t2", trait_people = 5L,
                          relatives_trait_people = 6L, both = 5L, relatives_trait_only = 1L))
  expect_match(printed, "t1 5 \\(2\\), t2 6 \\(2\\)", all = FALSE)
  expect_match(printed, "1 of 1 rg pairs have people only in the relatives trait's file, up to 1",
               all = FALSE)
})

test_that("a trait2 rule warns about probands missing from trait2's file", {
  result <- check_fixture(function(s) {
    s$trait_files$t2.tsv <- s$trait_files$t2.tsv[id != "c6"]
    with_trait2(s, trait2 = "t2", exclude_trait2 = "before")
  })
  expect_equal(result$findings[code == "trait2_rows_missing", .(severity, examples)],
               data.table(severity = "WARN", examples = "t1: 1 of 6 not in t2's file"))
  expect_false("rg_population_differs" %in% codes(result))
  same <- check_fixture(function(s) with_trait2(s, trait2 = "t2", exclude_trait2 = "before"))
  expect_false(any(c("trait2_rows_missing", "trait_population_differs") %in% codes(same)))
})

test_that("a plan with no rg writes rg_population.tsv with its header", {
  path <- write_fixture(function(s) {
    s$analyses <- s$analyses[analysis == "h2"]
    s
  })
  out <- tempfile("out")
  dir <- begin_step(out, "check")
  capture.output(ok <- run_check(path, out, dir, skip_pedsum))
  expect_true(ok)
  expect_equal(readLines(file.path(dir, "rg_population.tsv")),
               paste("trait", "relatives_trait", "trait_people", "relatives_trait_people",
                     "both", "relatives_trait_only", sep = "\t"))
})

test_that("in the image, a missing file stop says what the image can see", {
  withr::local_envvar(APPTAINER_CONTAINER = "/x/kit.sif")
  missing <- finding("file_missing", "plan file not found")
  other <- finding("trait_duplicate_id", "id listed twice")
  not_given <- finding("trait_file_missing", "no trait file given")
  not_found <- finding("trait_file_missing", "trait file not found")
  expect_match(missing_file_hint(missing, image = TRUE), "sees only")
  expect_match(missing_file_hint(not_found, image = TRUE), "sees only")
  expect_length(missing_file_hint(not_given, image = TRUE), 0)
  expect_length(missing_file_hint(missing, image = FALSE), 0)
  expect_length(missing_file_hint(other, image = TRUE), 0)
  expect_equal(kit_command("apptainer run IMAGE"), "apptainer run IMAGE")
  expect_equal(kit_command("nordicepimight"), "nordicepimight")
  expect_equal(kit_command("", image = FALSE), "pixi run")
  skip_on_os("windows")
  # A path that exists but is the wrong kind is not out of sight.
  wrong_kind <- finding("file_missing", "data_folder folder not found", examples = tempdir())
  expect_length(missing_file_hint(wrong_kind, image = TRUE), 0)
  # A trait file the plan puts outside the data folder adds its own folder.
  outside <- finding("trait_file_missing", "trait file not found",
                     examples = "/no-such-register/other/t2.tsv")
  expect_match(missing_file_hint(outside, "/reg/traits", image = TRUE)[2],
               "/no-such-register/other", fixed = TRUE)
  hidden <- finding("trait_file_missing", "trait file not found",
                    examples = file.path(tempdir(), "no-such-folder", c("t1.tsv", "t2.tsv")))
  hint <- missing_file_hint(hidden, "/reg/traits", image = TRUE)
  expect_length(hint, 2)
  expect_match(hint[1], "is found, but not no-such-folder in it", fixed = TRUE)
  expect_match(hint[2], "/reg/traits", fixed = TRUE)
  # Each line is whole: printed one after another, none starts with a space.
  expect_true(all(startsWith(hint, "check: ") & endsWith(hint, "\n")))
})

test_that("under Docker, ~ is allowed when HOME is a mounted folder", {
  # The images run Linux; a Windows HOME (C:/...) is never a container path.
  skip_on_os("windows")
  expect_null(image_path_problem("~/traits", image = TRUE, runtime = "docker",
                                 mounts = c("/", path.expand("~"))))
})

test_that("an image stops on a path it can't have", {
  expect_null(image_path_problem("D:/register/traits", image = FALSE))
  expect_match(image_path_problem("D:/register/traits", image = TRUE), "Windows path")
  expect_match(image_path_problem("d:\\register", image = TRUE, runtime = "apptainer"),
               "Windows path")
  expect_match(image_path_problem("~/traits", image = TRUE, runtime = "docker", mounts = "/"),
               "not your home folder")
  expect_null(image_path_problem("~/traits", image = TRUE, runtime = "apptainer"))
  expect_null(image_path_problem("/reg/traits", image = TRUE, runtime = "docker"))
  expect_null(image_path_problem("traits", image = TRUE, runtime = "docker"))

  path <- write_fixture(function(s) {
    s$site$data_folder <- "D:/register/traits"
    s
  })
  local_mocked_bindings(in_image = function() TRUE)
  findings <- read_study(path)$findings
  expect_equal(findings[code == "path_not_in_image", examples], "D:/register/traits")
  expect_false("file_missing" %in% findings$code)

  # The plan's trait files too.
  findings <- check_fixture(function(s) {
    s$traits[2, file := "D:/register/t2.tsv"]
    s
  })$findings
  expect_equal(findings[code == "path_not_in_image", examples], "D:/register/t2.tsv")
  expect_false("trait_file_missing" %in% findings$code)
})

test_that("absolute paths are used as given", {
  expect_equal(resolve_path("/root", c("a.tsv", "/data/b.tsv")), c("/root/a.tsv", "/data/b.tsv"))
  path <- write_fixture()
  site <- yaml::read_yaml(path)
  site$data_folder <- file.path(dirname(path), "data")
  site$pedigree_path <- file.path(dirname(path), "data", "pedigree.tsv")
  yaml::write_yaml(site, path)
  study <- read_study(path)$study
  expect_equal(study$data_folder, normalizePath(site$data_folder))
  expect_equal(study$pedigree_path, normalizePath(site$pedigree_path))
})

test_that("an invalid setting stops the run and is replaced by its default", {
  result <- check_fixture(function(s) {
    s$site$threads <- 0L
    s$plan$max_degree <- 9L
    s
  })
  expect_contains(codes(result, "STOP"), "config_value_invalid")
  study <- read_study(write_fixture(function(s) {
    s$plan$max_degree <- 9L
    s$plan$half_sibs_need_both_parents <- "maybe"
    s$site$multiple_birth_column <- c("delivery", "twin")
    s
  }))
  expect_equal(study$study$max_degree, 3L)
  expect_true(study$study$half_sibs_need_both_parents)
  expect_null(study$study$multiple_birth_column)
  expect_match(study$findings$message, "multiple_birth_column must be one column name",
               all = FALSE)
  rule <- study$findings[examples == "half_sibs_need_both_parents: maybe"]
  expect_equal(rule$code, "config_value_invalid")
  expect_match(rule$file, "plan\\.yaml$")
})

test_that("half_sibs_need_both_parents is on unless the plan says false", {
  expect_true(read_study(write_fixture())$study$half_sibs_need_both_parents)
  off <- read_study(write_fixture(function(s) {
    s$plan$half_sibs_need_both_parents <- FALSE
    s
  }))
  expect_false(off$study$half_sibs_need_both_parents)
  expect_equal(nrow(off$findings), 0)
})

test_that("a missing birth_date is one stop that names the pedigree file", {
  result <- check_fixture(cases$birth_date_missing)
  stops <- result$findings[severity == "STOP"]
  expect_equal(stops$code, "birth_date_missing")
  expect_match(stops$file, "pedigree\\.tsv$")
})

test_that("pedsum's exit code is reported when it fails, with or without findings", {
  dir <- tempfile("pedsum")
  dir.create(dir)
  writeLines(c("loading", "BLOCKED: cycle"), file.path(dir, "pedsum.log"))
  writeLines(c("check\tid\trow\tdetail\tn_refs", "cycle\tA\t2\tA -> B -> A\t"),
             file.path(dir, "validate.log"))
  blocked <- read_pedsum_findings(dir, 2L, "ped.tsv")
  expect_match(blocked$message, "failed \\(exit 2\\).*found: cycle \\(1\\)")
  expect_match(blocked$examples, "BLOCKED: cycle.*cycle A: A -> B -> A")
  found <- read_pedsum_findings(dir, 1L, "ped.tsv")
  expect_false(grepl("failed", found$message))
  unlink(file.path(dir, "validate.log"))
  killed <- read_pedsum_findings(dir, 3L, "ped.tsv")
  expect_match(killed$message, "failed \\(exit 3\\)")
  expect_equal(nrow(read_pedsum_findings(dir, 0L, "ped.tsv")), 1L)
})

test_that("pedigree coverage counts people with no trait row per birth decade (#1)", {
  inputs <- check_fixture()$inputs
  coverage <- pedigree_coverage(inputs$pedigree, inputs$population)
  expect_equal(coverage$birth_decade, c(1900L, 1920L, 1950L))
  expect_equal(coverage$people, c(2L, 4L, 6L))
  expect_equal(coverage$trait_row, c(0L, 0L, 6L))
  expect_equal(coverage$no_trait_row, c(2L, 4L, 0L))
})

test_that("the plan checksum ignores CRLF and matches the LF digest list's md5", {
  dir <- tempfile()
  dir.create(dir)
  on.exit(unlink(dir, recursive = TRUE))
  write_bytes <- function(name, text) {
    path <- file.path(dir, name)
    writeBin(charToRaw(text), path)
    path
  }
  lf <- list(plan_path = write_bytes("plan.yaml", "a: 1\nb: 2\n"),
             traits = write_bytes("traits.tsv", "trait\tcode\nt1\tF20\n"),
             analyses = write_bytes("analyses.tsv", "trait\nt1\n"))
  crlf <- list(plan_path = write_bytes("plan_crlf.yaml", "a: 1\r\nb: 2\r\n"),
               traits = write_bytes("traits_crlf.tsv", "trait\tcode\r\nt1\tF20\r\n"),
               analyses = write_bytes("analyses_crlf.tsv", "trait\r\nt1\r\n"))
  expect_identical(plan_checksum(crlf), plan_checksum(lf))
  # The value the kit computed before CRLF was handled: the md5 of the "name md5" lines.
  digest <- write_bytes("digest", paste0(names(plan_files(lf)), " ",
                                         unname(tools::md5sum(unlist(plan_files(lf)))),
                                         "\n", collapse = ""))
  expect_identical(plan_checksum(lf), unname(tools::md5sum(digest)))
  expect_false(identical(plan_checksum(lf),
                         plan_checksum(modifyList(lf, list(analyses = lf$traits)))))
})
