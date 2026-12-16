open Simulator_lib

let () =
  let config = Cli_config.parse () in
  Replay_runner.run config
