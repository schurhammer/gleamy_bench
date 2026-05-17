# Changelog

## NEXT

- Upgrade stdlib version; fix removed `list.range`.
- Added `max_samples` configuration to `Options` to restrict the number of
  samples collected per scenario. Defaults to 1,000,000 samples.
- Added the number of samples collected to output.
- Improved formatting when labels are wider than 20 characters.

## v0.6.0

- upgrade stdlib version
- move example to test directory

## v0.5.0

- add SetupFunction feature

## v0.3.0

- Change import structure from `import gleamy_bench` to `import gleamy/bench`
- Increase default benchmark duration to 2000ms, warmup to 500ms.
