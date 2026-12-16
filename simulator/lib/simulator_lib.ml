(* VMS Unified Umbrella Library *)

(* Data Layer *)
module Tvms = Vms_data.Tvms
module Preprocessor = Vms_data.Preprocessor
module Canonical_event = Vms_data.Canonical_event
module Quality_report = Vms_data.Quality_report
module Provenance = Vms_data.Provenance
module Replay_manifest = Vms_data.Replay_manifest

(* Engine Layer *)
module Market_book = Vms_engine.Market_book
module Algo_book = Vms_engine.Algo_book
module Execution_book = Vms_engine.Execution_book
module Order_book = Vms_engine.Order_book
module Reference_engine = Vms_engine.Reference_engine
module Io = Vms_engine.Io

(* Shell / Infrastructure Layer *)
module Affinity = Vms_shell.Affinity
module Backtest_utils = Vms_shell.Backtest_utils
module Backtest_recorder = Vms_shell.Backtest_recorder
module Feed_handler = Vms_shell.Feed_handler
module Execution_gateway = Vms_shell.Execution_gateway
module Simulated_harness = Vms_shell.Simulated_harness
module Subprocess_harness = Vms_shell.Subprocess_harness
module Cli_config = Vms_shell.Cli_config
module Replay_runner = Vms_shell.Replay_runner

(* Strategy Layer *)
module Exec_utils = Vms_strategies.Exec_utils
module Mm_utils = Vms_strategies.Mm_utils
module Mean_reversion_strategy = Vms_strategies.Mean_reversion_strategy
module Fast_quoter = Vms_strategies.Fast_quoter
module Slow_signal = Vms_strategies.Slow_signal
module Trader = Vms_strategies.Trader
module Portfolio_coordinator = Vms_strategies.Portfolio_coordinator
