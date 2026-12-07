test_that("a step needs the one before it to have finished", {
  out <- tempfile("out")
  expect_error(begin_step(out, "cohort"), "check has not finished")
  begin_step(out, "check")
  finish_step(out, "check")
  expect_true(dir.exists(begin_step(out, "cohort")))
})

test_that("an output folder that can't be created stops, saying what the image can see", {
  blocker <- tempfile("file")
  writeLines("x", blocker)
  out <- file.path(blocker, "out")
  expect_error(begin_step(out, "check"), "can't create the output folder")
  expect_error(create_out_dir(out, image = TRUE, runtime = "apptainer"), "sees only")
  expect_error(create_out_dir(out, "/reg/out", image = TRUE, runtime = "apptainer"),
               "export APPTAINER_BIND=/reg/out\n", fixed = TRUE)
  expect_error(create_out_dir(out, image = FALSE), "may write there")
  expect_error(run_selftest(out), "can't create the output folder")
  expect_match(bind_hint(runtime = "apptainer"), "link points to")
  expect_match(bind_hint(runtime = "docker"), "link points to")
})

test_that("under Docker, an output folder on the container's own disk stops the run", {
  skip_on_os("windows")
  mounts <- c("/", "/proc", "/work/my\\040site", "/etc/hosts")
  table <- tempfile()
  writeLines(sprintf("%d 1 0:1 / %s rw - overlay overlay rw", seq_along(mounts), mounts), table)
  expect_equal(mount_points(table), c("/", "/proc", "/work/my site", "/etc/hosts"))
  expect_null(mount_points(tempfile()))
  seen <- mount_points(table)
  expect_true(on_mount("/work/my site/out/1_check", seen))
  expect_true(on_mount("/work/my site", seen))
  expect_false(on_mount("/work/my sites/out", seen))
  expect_false(on_mount("/data/out", seen))

  out <- file.path(tempfile("study"), "out")
  as_docker <- function(mounts) {
    create_out_dir(out, image = TRUE, runtime = "docker", mounts = mounts)
  }
  expect_error(as_docker(c("/", "/proc")), "container's own disk.*-w \"\\$PWD\"")
  expect_false(dir.exists(out))
  expect_equal(as_docker(c("/", dirname(dirname(out)))), out)
  unlink(out, recursive = TRUE)
  # No mount table, Apptainer, and a checkout all create it.
  expect_equal(as_docker(NULL), out)
  unlink(out, recursive = TRUE)
  expect_equal(create_out_dir(out, image = TRUE, runtime = "apptainer", mounts = "/"), out)
  unlink(out, recursive = TRUE)
  expect_equal(create_out_dir(out, image = FALSE, runtime = "docker", mounts = "/"), out)
})

test_that("the hint lists the folders a run names, read from the site file as written", {
  skip_on_os("windows")
  expect_equal(full_path("/a//b/./c/../d/"), "/a/b/d")
  expect_equal(full_path("out/x", from = "/work"), "/work/out/x")
  dir <- tempfile("site")
  dir.create(dir)
  site <- file.path(dir, "site.yaml")
  yaml::write_yaml(list(site = "x", plan = "/opt/kit/plan/initial.yaml",
                        data_folder = "/reg/traits", pedigree_path = "/reg/ped/pedigree.tsv"),
                   site)
  # None of these folders exists here; /opt/kit is the image's own.
  expect_setequal(run_folders(site, "/results/out/"), c(dir, "/reg/traits", "/reg/ped", "/results"))
  # A folder inside another is dropped, and relative paths start at the site file.
  yaml::write_yaml(list(data_folder = "traits", pedigree_path = "../ped/pedigree.tsv",
                        plan = "plan/initial.yaml"), site)
  expect_setequal(run_folders(site, file.path(dir, "out")),
                  c(dir, file.path(dirname(dir), "ped")))
  # A site file that can't be read still gives its own folder and OUT/'s.
  expect_setequal(run_folders(file.path(dir, "none.yaml"), "/results/out"), c(dir, "/results"))
  # OUT/ directly under the root is named itself, not the root.
  expect_setequal(run_folders(file.path(dir, "none.yaml"), "/out"), c(dir, "/out"))
  # A site file that is a link is read from its target's folder, as read_study reads it.
  real <- tempfile("real")
  dir.create(real)
  yaml::write_yaml(list(data_folder = "traits"), file.path(real, "site.yaml"))
  home <- tempfile("home")
  dir.create(home)
  file.symlink(file.path(real, "site.yaml"), file.path(home, "site.yaml"))
  expect_setequal(run_folders(file.path(home, "site.yaml")),
                  c(normalizePath(home), normalizePath(real)))

  expect_match(bind_hint(c("/reg/traits", "/results"), "apptainer"),
               "\n  export APPTAINER_BIND=/reg/traits,/results\n", fixed = TRUE)
  expect_match(bind_hint(c("/reg/my traits", "/results"), "apptainer"),
               "export APPTAINER_BIND='/reg/my traits,/results'", fixed = TRUE)
  expect_match(bind_hint(c("/reg/my traits", "/out"), "docker", "nordicepimight", mounts = "/"),
               "docker run -v '/reg/my traits:/reg/my traits' -v /out:/out IMAGE nordicepimight",
               fixed = TRUE)
})

test_that("a path that is not found is explained by what the kit does see", {
  skip_on_os("windows")
  dir <- normalizePath(tempfile("seen"), mustWork = FALSE)
  dir.create(file.path(dir, "reg"), recursive = TRUE)
  writeLines("x", file.path(dir, "reg", "t1.tsv"))
  expect_null(explain_missing(file.path(dir, "reg", "t1.tsv")))
  expect_equal(explain_missing(file.path(dir, "elsewhere", "ped", "pedigree.tsv")),
               sprintf("%s is found, but not elsewhere in it", dir))
  file.symlink(file.path(dir, "hidden", "pedigree.tsv"), file.path(dir, "reg", "pedigree.tsv"))
  expect_equal(explain_missing(file.path(dir, "reg", "pedigree.tsv")),
               sprintf("%s is a link to %s, which is not found",
                       file.path(dir, "reg", "pedigree.tsv"),
                       file.path(dir, "hidden", "pedigree.tsv")),
               ignore_attr = TRUE)
  # The hint then names the folder the link points into.
  linked <- finding("file_missing", "pedigree_path file not found",
                    examples = file.path(dir, "reg", "pedigree.tsv"))
  expect_match(missing_file_hint(linked, file.path(dir, "reg"), image = TRUE)[2],
               file.path(dir, "hidden"), fixed = TRUE)
  file.symlink("../hidden", file.path(dir, "reg", "more"))
  expect_match(explain_missing(file.path(dir, "reg", "more", "t2.tsv")),
               sprintf("is a link to %s, which", file.path(dir, "hidden")), fixed = TRUE)
})

test_that("study and a step each name themselves in their usage", {
  expect_error(run_study(character()), "usage: pixi run study SITE.yaml OUT/", fixed = TRUE)
  expect_error(run_step("check", run_check, "site.yaml"),
               "usage: pixi run check SITE.yaml OUT/", fixed = TRUE)
})

test_that("starting a step deletes its own and every later step's output", {
  out <- tempfile("out")
  for (step in STEPS) {
    dir.create(step_dir(out, step), recursive = TRUE)
    writeLines("x", file.path(step_dir(out, step), "DONE"))
  }
  writeLines("x", file.path(out, "h2.tsv"))
  writeLines("x", file.path(out, "report.html"))
  begin_step(out, "cohort")
  expect_true(file.exists(file.path(step_dir(out, "check"), "DONE")))
  expect_false(file.exists(file.path(step_dir(out, "cohort"), "DONE")))
  expect_false(any(dir.exists(vapply(STEPS[3:6], step_dir, "", out = out))))
  expect_false(file.exists(file.path(out, "h2.tsv")))
  expect_false(file.exists(file.path(out, "report.html")))
})

test_that("later steps stop when an input changed after check", {
  local_threads()
  path <- write_fixture(function(s) {
    s$traits[2, file := "./t1.tsv"]
    s
  })
  out <- tempfile("out")
  capture.output(run_step("check", run_check, c(path, out)))
  recorded <- yaml::read_yaml(file.path(out, "1_check", "run.yaml"))$inputs
  expect_equal(sum(grepl("t1.tsv$", vapply(recorded, `[[`, "", "path"))), 1L)
  expect_equal(lengths(changed_inputs(path, out)), c(changed = 0L, gone = 0L))
  analyses <- file.path(dirname(path), "plan", "analyses.tsv")
  cat("\n", file = analyses, append = TRUE)
  expect_equal(changed_inputs(path, out),
               list(changed = c(analyses = normalizePath(analyses)),
                    gone = stats::setNames(character(), character())))
  expect_error(run_step("cohort", run_cohort, c(path, out)),
               "differ from what.*rerun `pixi run check`")
})

test_that("the same inputs in another folder are not a change", {
  local_threads()
  path <- write_fixture()
  out <- tempfile("out")
  capture.output(run_step("check", run_check, c(path, out)))
  # A second copy of the same study: every path differs, every byte is the same.
  moved <- write_fixture()
  expect_false(dirname(moved) == dirname(path))
  expect_equal(lengths(changed_inputs(moved, out)), c(changed = 0L, gone = 0L))
  cat("id\tstatus\n", file = file.path(dirname(moved), "data", "t2.tsv"), append = TRUE)
  expect_equal(names(changed_inputs(moved, out)$changed), "t2.tsv")
  # A trait file check did not read is a change too.
  renamed <- write_fixture(function(s) {
    s$traits[2, file := "other.tsv"]
    names(s$trait_files)[2] <- "other.tsv"
    s
  })
  found <- changed_inputs(renamed, out)
  expect_contains(names(found$changed), "other.tsv")
  expect_equal(names(found$gone), "t2.tsv")
  # t2.tsv is unread, not missing: the step says to rerun check, not that a file is gone.
  expect_error(run_step("cohort", run_cohort, c(renamed, out)), "differ from what")
})

test_that("an input that can't be read after check is named as changed", {
  skip_on_os("windows")
  local_threads()
  path <- write_fixture()
  out <- tempfile("out")
  capture.output(run_step("check", run_check, c(path, out)))
  locked <- file.path(dirname(path), "data", "t1.tsv")
  Sys.chmod(locked, "000")
  withr::defer(Sys.chmod(locked, "644"))
  skip_if(file.access(locked, 4) == 0, "this user reads any file")
  expect_equal(changed_inputs(path, out)$changed, c(t1.tsv = normalizePath(locked)))
})

test_that("under Docker the hint leaves out mounted folders and the container's own", {
  skip_on_os("windows")
  own <- tempfile("data")
  dir.create(own)
  hint <- bind_hint(c(own, "/work/site", "/no-such-register/traits"), "docker", "nordicepimight",
                    mounts = c("/", "/work"))
  expect_match(hint, paste("docker run -v \"$PWD\":\"$PWD\" -w \"$PWD\"",
                           "-v /no-such-register/traits:/no-such-register/traits IMAGE"),
               fixed = TRUE)
  expect_no_match(hint, own, fixed = TRUE)
  expect_no_match(hint, "/work/site", fixed = TRUE)
  # Every folder mounted: nothing to mount, so no hint.
  expect_null(bind_hint(c("/work/site", "/work/traits"), "docker", mounts = c("/", "/work")))
  # Only the container's own folder to say: no empty -v flag.
  expect_match(bind_hint(own, "docker", "nordicepimight", mounts = "/"),
               "docker run -v \"$PWD\":\"$PWD\" -w \"$PWD\" IMAGE nordicepimight", fixed = TRUE)
  # Apptainer shows the server's own paths, so every folder is listed.
  expect_match(bind_hint(c(own, "/work/site"), "apptainer", mounts = c("/", "/work")),
               paste0("APPTAINER_BIND=", own, ",/work/site"), fixed = TRUE)
})

test_that("later steps stop when the kit is not the one check ran with", {
  local_threads()
  path <- write_fixture()
  out <- tempfile("out")
  capture.output(run_step("check", run_check, c(path, out)))
  expect_silent(stop_if_kit_changed(out))
  other <- utils::modifyList(kit_source(), list(commit = "another"))
  expect_error(stop_if_kit_changed(out, other), "with another kit")
  record <- file.path(out, "1_check", "run.yaml")
  recorded <- yaml::read_yaml(record)
  recorded$kit <- NULL
  yaml::write_yaml(recorded, record)
  expect_error(run_step("cohort", run_cohort, c(path, out)), "not recorded")
})

test_that("a later step names inputs that are gone instead of calling them changed", {
  local_threads()
  path <- write_fixture()
  out <- tempfile("out")
  capture.output(run_step("check", run_check, c(path, out)))
  unlink(file.path(dirname(path), "plan", "analyses.tsv"))
  expect_error(run_step("cohort", run_cohort, c(path, out)),
               "not found now:\\s+analyses \\(check read \\S*analyses\\.tsv\\)")
})

test_that("the image's template points at the plan in the image", {
  site <- site_template(test_path("../../../../local/example.yaml"))
  expect_equal(yaml::yaml.load(paste(site, collapse = "\n"))$plan,
               "/opt/kit/plan/initial.yaml")
  plan_line <- grep("^plan:", site, value = TRUE)
  original <- grep("^plan:", readLines(test_path("../../../../local/example.yaml")), value = TRUE)
  expect_equal(regexpr("#", plan_line), regexpr("#", original))
  expect_match(paste(site[1:3], collapse = " "), "APPTAINER_BIND.*-v at the same path")

  example <- tempfile(fileext = ".yaml")
  writeLines(c("# checkout only", "site: x", "plan: ../plan/complete.yaml # tight"), example)
  site <- site_template(example)
  expect_equal(site[-(1:3)], c("site: x", "plan: /opt/kit/plan/complete.yaml # tight"))
  writeLines("site: x", example)
  expect_error(site_template(example), "no `plan: ../plan/...` line")
})

test_that("the image lists its own commands", {
  expect_false("template" %in% kit_commands(image = FALSE))
  expect_contains(kit_commands(image = TRUE), c("study", "check", "template", "pedsum", "help"))
})

test_that("mount points decode mountinfo's octal escapes", {
  info <- withr::local_tempfile()
  writeLines(c("1 0 0:1 / / rw - overlay overlay rw",
               "2 1 0:2 / /work/a\\040b rw - ext4 /dev/x rw",
               "3 1 0:3 / /work/c\\134d rw - ext4 /dev/y rw"), info)
  expect_equal(mount_points(info), c("/", "/work/a b", "/work/c\\d"))
  expect_true(on_mount("/work/c\\d/out", mount_points(info)))
})

test_that("an image tells Apptainer from Docker and names the command the user typed", {
  expect_equal(container_runtime(c("/x/kit.sif", "")), "apptainer")
  expect_equal(container_runtime(c("", "/x/kit.sif")), "apptainer")
  marker <- withr::local_tempfile()
  writeLines("", marker)
  expect_equal(container_runtime(c("", ""), docker_marker = marker), "docker")
  # Neither Apptainer's variables nor Docker's marker: assume nothing about mounts or disk.
  expect_equal(container_runtime(c("", ""), docker_marker = tempfile()), "other")
  expect_match(bind_hint("/srv/reg", runtime = "other"),
               "Make each visible at its own path:\n  /srv/reg", fixed = TRUE)
  # Only Docker's own disk is deleted on exit; another runtime's output folder is created.
  out <- file.path(withr::local_tempdir(), "out")
  expect_equal(create_out_dir(out, image = TRUE, runtime = "other", mounts = "/"), out)
  expect_error(create_out_dir(file.path(withr::local_tempdir(), "out"), image = TRUE,
                              runtime = "docker", mounts = "/"), "container's own disk")
  expect_match(bind_hint(runtime = "apptainer"), "export APPTAINER_BIND=/path/to/folder\n",
               fixed = TRUE)
  expect_match(bind_hint(runtime = "apptainer"), "SINGULARITY_BIND", fixed = TRUE)
  expect_match(bind_hint(runtime = "docker", command = "nordicepimight"),
               "docker run -v /path/to/folder:/path/to/folder IMAGE nordicepimight", fixed = TRUE)
  expect_no_match(bind_hint(runtime = "docker", command = "nordicepimight"), "BIND")
  expect_equal(kit_command("", image = TRUE), "nordicepimight")
  expect_equal(kit_command("", image = FALSE), "pixi run")
})

test_that("every step runs with the site's threads in each pool", {
  # Each case in a fresh R: pedigreegraph's pool is fixed once used in a process.
  seen <- function(site_threads) {
    path <- write_fixture(function(s) {
      s$site$threads <- site_threads
      s
    })
    out <- run_kit_rscript(c(
      sprintf("run_step('check', function(...) {cat('threads', data.table::getDTthreads(),
               getOption('mc.cores'), pedigreegraph::thread_budget(), '\\n'); TRUE}, c(%s, %s))",
              deparse(path), deparse(tempfile("out")))
    ))
    line <- grep("^threads ", out, value = TRUE)
    if (length(line) != 1) stop(paste(out, collapse = "\n"))
    stats::setNames(as.integer(strsplit(line, " ")[[1]][2:4]), c("dt", "mc", "pg"))
  }
  # data.table caps its threads at the cores.
  expect_equal(seen(3L), c(dt = min(3L, parallel::detectCores()), mc = 3L, pg = 3L))
  # read_study gives an invalid value the default, 1; check reports it.
  expect_equal(seen("many"), c(dt = 1L, mc = 1L, pg = 1L))
})
