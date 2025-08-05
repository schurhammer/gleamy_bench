import gleam/bool
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import gleam/string_tree

@external(erlang, "os", "perf_counter")
fn perf_counter(_resolution: Int) -> Int {
  panic as "not implemented"
}

/// timestamp in milliseconds
@external(javascript, "../gleamy_bench_ffi.mjs", "now")
pub fn now() -> Float {
  let ns = perf_counter(1_000_000_000)
  int.to_float(ns) /. 1_000_000.0
}

pub type Input(a) {
  Input(label: String, value: a)
}

pub type Function(a, b) {
  Function(label: String, function: fn(a) -> b)
  SetupFunction(label: String, setup_function: fn(a) -> fn(a) -> b)
}

pub type Set {
  Set(input: String, function: String, reps: List(Float))
}

pub type Metric {
  P(Int)
  IPS
  Min
  Max
  Mean
  SD
  SDPercent
  Custom(name: String, calculate: fn(Set) -> Float)
}

pub type DisplaySettings {
  DisplaySettings(
    label_width: Int,
    column_width: Int,
    quiet_output: Bool,
    decimals: Int,
  )
}

pub const default_display = DisplaySettings(
  label_width: 20,
  column_width: 14,
  quiet_output: False,
  decimals: 4,
)

pub const default_warmup_ms = 500

pub const default_measurement_ms = 2000

pub type HasNotRan

pub type HasRan

pub opaque type BenchMark(a, b, state) {
  BenchMark(
    rev_inputs: List(Input(a)),
    rev_functions: List(Function(a, b)),
    display: DisplaySettings,
    warmup_ms: Int,
    measurement_ms: Int,
    results: List(Set),
  )
}

pub fn new() -> BenchMark(a, b, HasNotRan) {
  BenchMark(
    rev_inputs: [],
    rev_functions: [],
    display: default_display,
    warmup_ms: default_warmup_ms,
    measurement_ms: default_measurement_ms,
    results: [],
  )
}

pub fn add_input(
  bench: BenchMark(a, b, HasNotRan),
  label: String,
  value: a,
) -> BenchMark(a, b, HasNotRan) {
  let rev_inputs = [Input(label, value), ..bench.rev_inputs]

  BenchMark(..bench, rev_inputs:)
}

pub fn add_function(
  bench: BenchMark(a, b, HasNotRan),
  label: String,
  fun: fn(a) -> b,
) -> BenchMark(a, b, HasNotRan) {
  use <- bool.lazy_guard(bench.rev_inputs == [], fn() {
    panic as "Should have inputs already"
  })

  let rev_functions = [Function(label, fun), ..bench.rev_functions]

  BenchMark(..bench, rev_functions:)
}

pub fn add_setup_function(
  bench: BenchMark(a, b, HasNotRan),
  label: String,
  fun: fn(a) -> fn(a) -> b,
) -> BenchMark(a, b, HasNotRan) {
  use <- bool.lazy_guard(bench.rev_inputs == [], fn() {
    panic as "Should have inputs already"
  })

  let rev_functions = [SetupFunction(label, fun), ..bench.rev_functions]

  BenchMark(..bench, rev_functions:)
}

/// Customize display settings, check out: `bench.default_display`
pub fn display_settings(
  bench: BenchMark(a, b, HasNotRan),
  display: DisplaySettings,
) -> BenchMark(a, b, HasNotRan) {
  BenchMark(..bench, display:)
}

/// Set warmup in milliseconds and measurement in milliseconds
pub fn set_duration(
  bench: BenchMark(a, b, HasNotRan),
  warmup_ms: Int,
  measurement_ms: Int,
) {
  BenchMark(..bench, warmup_ms:, measurement_ms:)
}

pub fn run(bench: BenchMark(a, b, HasNotRan)) -> BenchMark(a, b, HasRan) {
  use <- bool.lazy_guard(bench.rev_functions == [], fn() {
    panic as "Should have functions already"
  })

  let display = bench.display

  let results =
    list.fold_right(bench.rev_inputs, [], fn(out, input) {
      let Input(input_label, input_value) = input

      list.fold_right(bench.rev_functions, out, fn(out, function) {
        let #(fun_label, fun) = case function {
          Function(label, fun) -> #(label, fun)
          SetupFunction(label, setup_fun) -> #(label, setup_fun(input_value))
        }

        case display.quiet_output {
          True -> Nil
          False ->
            io.println("benching set " <> input_label <> " " <> fun_label)
        }

        let _warmup =
          repeat_until(int.to_float(bench.warmup_ms), input_value, fun)
        let timings =
          repeat_until(int.to_float(bench.measurement_ms), input_value, fun)

        [Set(input_label, fun_label, timings), ..out]
      })
    })

  BenchMark(..bench, results:)
}

pub fn display(bench: BenchMark(a, b, HasRan), metrics: List(Metric)) {
  let header = header_row(metrics, bench.display)
  let body = list.map(bench.results, stat_row(_, metrics, bench.display))
  [header, ..body]
  |> string.join("\n")
}

fn mean(data: List(Float)) -> Float {
  let count = int.to_float(list.length(data))
  float.sum(data) /. count
}

fn standard_deviation(data: List(Float)) -> Float {
  let count = int.to_float(list.length(data))
  let mean = mean(data)
  let assert Ok(value) =
    {
      float.sum(
        list.map(data, fn(x) {
          let y = x -. mean
          y *. y
        }),
      )
      /. count
    }
    |> float.square_root()
  value
}

fn min(data: List(Float)) -> Float {
  let first = case data {
    [x, ..] -> x
    _ -> 0.0
  }
  list.fold(data, first, fn(a, x) { float.min(a, x) })
}

fn percentile(n: Int, data: List(Float)) {
  let data =
    data
    |> list.sort(float.compare)
    |> list.drop(n * list.length(data) / 100)
  case data {
    [x, ..] -> x
    _ -> 0.0
  }
}

fn max(data: List(Float)) -> Float {
  let first = case data {
    [x, ..] -> x
    _ -> 0.0
  }
  list.fold(data, first, fn(a, x) { float.max(a, x) })
}

fn do_repeat_until(
  acc: List(Float),
  stop: Float,
  value: a,
  fun: fn(a) -> b,
) -> List(Float) {
  let start = now()
  let _result = fun(value)
  let end = now()
  case end {
    _ if end <. stop -> do_repeat_until([end -. start, ..acc], stop, value, fun)
    _ -> acc
  }
}

fn repeat_until(duration: Float, value: a, fun: fn(a) -> b) {
  do_repeat_until([], now() +. duration, value, fun)
}

pub fn do_repeat(n: Int, input: a, fun: fn(a) -> b) {
  case n {
    0 -> Nil
    _ -> {
      let _result = fun(input)
      do_repeat(n - 1, input, fun)
    }
  }
}

pub fn repeat(n: Int, fun: fn(a) -> b) {
  fn(input: a) { do_repeat(n, input, fun) }
}

fn format_float(f: Float, display: DisplaySettings) {
  let decimals = display.decimals
  let column_width = display.column_width
  let assert Ok(factor) = int.power(10, int.to_float(decimals))
  let whole = float.truncate(f)
  let decimal = float.truncate(f *. factor) - whole * float.truncate(factor)

  let integers =
    string.pad_start(int.to_string(whole), column_width - decimals - 1, " ")

  let decimals = string.pad_start(int.to_string(decimal), display.decimals, "0")

  integers <> "." <> decimals
}

fn header_row(metrics: List(Metric), display: DisplaySettings) -> String {
  let input_header = string.pad_end("Input", display.label_width, " ")
  let function_header = string.pad_end("Function", display.label_width, " ")

  let output =
    string_tree.new()
    |> string_tree.append(input_header <> "|")
    |> string_tree.append(function_header <> "|")

  list.fold(metrics, output, fn(output, metric) {
    let metric = case metric {
      P(n) -> "P" <> int.to_string(n)
      IPS -> "IPS"
      Min -> "Min"
      Max -> "Max"
      Mean -> "Mean"
      SD -> "SD"
      SDPercent -> "SD%"
      Custom(name, _) -> name
    }
    let metric_str = string.pad_start(metric, display.label_width, " ")
    string_tree.append(output, metric_str <> "|")
  })
  |> string_tree.to_string
}

fn stat_row(set: Set, metrics: List(Metric), display: DisplaySettings) -> String {
  [
    string.pad_end(set.input, display.label_width, " "),
    string.pad_end(set.function, display.label_width, " "),
    ..list.map(metrics, fn(stat) {
      let stat = case stat {
        P(n) -> percentile(n, set.reps)
        IPS ->
          1000.0 *. int.to_float(list.length(set.reps)) /. float.sum(set.reps)
        Min -> min(set.reps)
        Max -> max(set.reps)
        Mean -> mean(set.reps)
        SD -> standard_deviation(set.reps)
        SDPercent -> 100.0 *. standard_deviation(set.reps) /. mean(set.reps)
        Custom(_, calc) -> calc(set)
      }
      stat
      |> format_float(display)
      |> string.pad_start(display.column_width, " ")
    })
  ]
  |> string.join("|")
}
