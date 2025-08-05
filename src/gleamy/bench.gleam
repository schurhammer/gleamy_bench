import gleam/bool
import gleam/dict
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/result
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

type Input(a) {
  Input(label: String, value: a)
}

type Function(a, b) {
  Function(label: String, function: fn(a) -> b)
  SetupFunction(label: String, setup_function: fn(a) -> fn(a) -> b)
}

pub type Set {
  Set(input: String, function: String, reps: List(Float))
}

/// Set with formatted the strings for display
type DisplaySet {
  DisplaySet(input: String, function: String, columns: List(String))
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

pub const default_warmup_ms = 500

pub const default_measurement_ms = 2000

pub const min_column_width = 6

pub const min_label_width = 10

pub const default_decimals = 4

pub type HasNotRan

pub type HasRan

pub opaque type BenchMark(a, b, state) {
  BenchMark(
    rev_inputs: List(Input(a)),
    rev_functions: List(Function(a, b)),
    warmup_ms: Int,
    measurement_ms: Int,
    quiet_output: Bool,
    decimals: Int,
    results: List(Set),
  )
}

pub fn new() -> BenchMark(a, b, HasNotRan) {
  BenchMark(
    rev_inputs: [],
    rev_functions: [],
    warmup_ms: default_warmup_ms,
    measurement_ms: default_measurement_ms,
    quiet_output: False,
    decimals: default_decimals,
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

/// How many decimals to show
pub fn decimals(
  bench: BenchMark(a, b, HasNotRan),
  decimals: Int,
) -> BenchMark(a, b, HasNotRan) {
  BenchMark(..bench, decimals:)
}

/// Don't print to stdout
pub fn quiet_output(
  bench: BenchMark(a, b, HasNotRan),
) -> BenchMark(a, b, HasNotRan) {
  BenchMark(..bench, quiet_output: True)
}

/// Set warmup and measurement in milliseconds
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

  io.println("")

  let results =
    list.fold_right(bench.rev_inputs, [], fn(out, input) {
      let Input(input_label, input_value) = input

      list.fold_right(bench.rev_functions, out, fn(out, function) {
        let #(fun_label, fun) = case function {
          Function(label, fun) -> #(label, fun)
          SetupFunction(label, setup_fun) -> #(label, setup_fun(input_value))
        }

        case bench.quiet_output {
          True -> Nil
          False -> io.println("Benching...")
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
  let into_label_width = fn(into_length: fn(Set) -> Int) {
    bench.results
    |> list.map(into_length)
    |> list.max(int.compare)
    |> result.unwrap(min_label_width)
    |> int.max(min_label_width)
  }

  let input_str_length = fn(res: Set) { string.length(res.input) }
  let input_label_width = into_label_width(input_str_length)
  let function_str_length = fn(res: Set) { string.length(res.function) }
  let function_label_width = into_label_width(function_str_length)

  let display_sets =
    list.map(bench.results, fn(set) {
      into_display_set(
        input_label_width,
        function_label_width,
        set,
        metrics,
        bench.decimals,
      )
    })

  let column_widths =
    list.fold(display_sets, dict.new(), fn(column_widths, set) {
      use acc, column, idx <- list.index_fold(set.columns, column_widths)
      let item_col_width = string.length(column)

      dict.upsert(acc, idx, fn(highest_col_width) {
        case highest_col_width {
          Some(highest_col_width) -> int.max(highest_col_width, item_col_width)
          None -> int.max(min_column_width, item_col_width)
        }
      })
    })

  let header =
    header_row(input_label_width, function_label_width, metrics, column_widths)

  let body =
    display_sets
    |> list.map(fn(set) { display_set_into_str(set, column_widths) })
    |> string.join("\n")

  string_tree.new()
  |> string_tree.append(header)
  |> string_tree.append("\n" <> body <> "\n")
  |> string_tree.to_string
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

fn header_row(
  input_label_length: Int,
  function_label_length: Int,
  metrics: List(Metric),
  column_widths: dict.Dict(Int, Int),
) -> String {
  let input_header = string.pad_end("Input", input_label_length, " ")
  let function_header = string.pad_end("Function", function_label_length, " ")

  let output =
    string_tree.new()
    |> string_tree.append(
      "| " <> input_header <> " | " <> function_header <> " | ",
    )

  list.index_fold(metrics, output, fn(output, metric, idx) {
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

    let column_width = get_column_width(column_widths, idx)
    let column_str = string.pad_start(metric, column_width, " ")
    string_tree.append(output, column_str <> " | ")
  })
  |> string_tree.to_string
}

fn into_display_set(
  input_label_width: Int,
  function_label_width: Int,
  set: Set,
  metrics: List(Metric),
  decimals: Int,
) -> DisplaySet {
  let input = string.pad_end(set.input, input_label_width, " ")
  let function = string.pad_end(set.function, function_label_width, " ")

  let columns =
    list.map(metrics, fn(metric) {
      let f = case metric {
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

      // format float
      let assert Ok(factor) = int.power(10, int.to_float(decimals))
      let integer = float.truncate(f)
      let decimal =
        float.truncate(f *. factor) - integer * float.truncate(factor)

      let integers = int.to_string(integer)
      let decimals = int.to_string(decimal)

      integers <> "." <> decimals
    })

  DisplaySet(input, function:, columns:)
}

fn display_set_into_str(set: DisplaySet, column_widths: dict.Dict(Int, Int)) {
  let output =
    string_tree.append(
      string_tree.new(),
      "| " <> set.input <> " | " <> set.function <> " | ",
    )

  list.index_fold(set.columns, output, fn(output, column, idx) {
    let column_width = get_column_width(column_widths, idx)
    let column_str = string.pad_start(column, column_width, " ")

    string_tree.append(output, column_str <> " | ")
  })
  |> string_tree.to_string
}

fn get_column_width(column_widths: dict.Dict(Int, Int), col_idx: Int) {
  dict.get(column_widths, col_idx) |> result.unwrap(min_column_width)
}
