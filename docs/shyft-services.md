# Shyft services: what the chart relies on

The chart targets Shyft `37.4.0-1.1` (upstream commit `886e7aef`). Rechecked the service layout, port and
environment handling, drms registration, and task run code against the tagged
[`service`](https://gitlab.com/shyft-os/shyft/-/tree/37.4.0-1.1/examples/hydrology/service) and
[`task`](https://gitlab.com/shyft-os/shyft/-/tree/37.4.0-1.1/examples/hydrology/task) sources. Those trees did
not change between `37.3.0-1.1` and `37.4.0-1.1`.

The current upstream registry manifest is `sha256:c79502dc94168337a7a3f6418a085b373e1d6edaef722ed86733672aa60ef993`,
a single Linux amd64 image with image user `ci`. The `37.4.0-1.1` image passed both kind lanes on the
[0.1.1 release commit](https://github.com/Bevisera-AS/shyft-deployment/actions/runs/52611689303).
The parts marked **tested** refer to the named scenario and its scope. The kind runs do not verify the
real platform profiles or a production workload.

## Services

Each service is one script in `/opt/shyft/hydrology/service/`. Port = base port + 2 × relative port. The
relative ports are hard-coded in `config.py`; only the base is configurable.

| Service | Script | Relative port | Port at base 20000 | Database under the root | Host variable |
|---|---|---|---|---|---|
| task | `task.py` | 0 | 20000 | `task/db` | `SHYFT_TASK_HOST` |
| rmd (region model description) | `rmd.py` | 1 | 20002 | `gcd/db` | `SHYFT_GCD_HOST` |
| parameter | `parameter.py` | 2 | 20004 | `parameter/db` | `SHYFT_PARAMETER_HOST` |
| state | `state.py` | 3 | 20006 | `state/db` | `SHYFT_STATE_HOST` |
| drms | `drms.py` | 4 | 20008 | none | `SHYFT_DRMS_HOST` |
| dtss | `dtss.py` | 5 | 20010 | `dtss/db` | `SHYFT_DTSS_HOST` |
| dstm | `dstm.py` | 6 | 20012 | none | `SHYFT_DSTM_HOST` |
| stm | `stm.py` | 7 | 20014 | `stm/db` | `SHYFT_STM_HOST` |
| goal_function | `goal_function.py` | 8 | 20016 | `goal_function/db` | `SHYFT_GOAL_FUNCTION_HOST` |

- rmd replaced gcd (geo cell data), which Shyft 28 still shipped. Its database directory and its host
  variable still say `gcd`.
- Base + 2 × relative + 1 is reserved for a web API. These scripts do not start it, so nothing listens there
  (**tested**: the chart exposes no such port).
- The protocol is binary, over TCP, without authentication or TLS. Probes can only be TCP connects. A probe
  connection that opens and closes logs nothing on the server.

## Configuration

Every script takes the same arguments; each falls back to an environment variable.

| Argument | Variable | Default | Meaning |
|---|---|---|---|
| `--base-port` | `SHYFT_SERVICE_BASE_PORT` | 20000 | Base port. 0 means "not set" |
| `--interface` | `SHYFT_SERVICE_INTERFACE` | `127.0.0.1` | Address to listen on |
| `--root-dir` | `SHYFT_SERVICE_ROOT` | `/tmp/shyft_root` | Root of the databases; created if missing |
| `--host` | `SHYFT_SERVICE_HOST` | `localhost` | Where a client finds the other services |
| | `SHYFT_<SERVICE>_HOST` | the host above | Per-service override, see the table |
| | `SHYFT_LOGGING_CONFIG_DIR` | the script directory | Directory with `logging_config.ini` |

- `SHYFT_DTSS_CACHE` exists in `config.py` but has no effect: the scripts pass 10 GiB, and the variable is
  only read for values below 5 MB.
- `--task-host` is parsed and never used: a drms finds task through `--host`. `--drms-port` does not change
  the port a drms listens on.

How the chart sets them:

- Core containers get `SHYFT_SERVICE_BASE_PORT`, `SHYFT_SERVICE_ROOT=/shyft-var` and
  `SHYFT_SERVICE_INTERFACE=0.0.0.0`, and no host: they share a pod, so `localhost` is right. A shell in any
  core container therefore has a working Shyft client configuration.
- A drms gets `--interface $(POD_IP) --host <core Service> --root-dir /tmp`.
- Test pods get `SHYFT_SERVICE_HOST=<core Service>`.
- Every pod has `enableServiceLinks: false`. Kubernetes would otherwise inject `<SERVICE>_SERVICE_HOST` for
  each Service in the namespace; for a Service named `shyft` that is `SHYFT_SERVICE_HOST`, with the cluster
  IP in it (**tested**: `ci/02-non-default-values.yaml` names the Service `shyft`).
- `PYTHONUNBUFFERED=1`: the registration messages below are `print()` calls. Buffered, they would not show
  up in `kubectl logs` until much later.

## drms registration

Task keeps the list of drms in memory. There is no API to read it.

1. A drms starts its server, then calls task: "register `<interface>:<port>`". It retries for 10 seconds,
   printing `Failed to register …` and then `Successfully registered`. After those 10 seconds a success
   prints nothing: a drms that started long before task registers silently, and only its failures show.
2. It repeats the call every 5 seconds for as long as it runs. Registering twice is harmless. This is what
   brings the list back after task restarts (**tested**: `hack/persistence-test.sh`).
3. On SIGTERM it calls "unregister" and exits (**tested**: `hack/drms-test.sh`, scale down).
4. For a run, task takes the first drms in its queue, checks that it answers, uses it, and puts it back at
   the end. So runs rotate over the drms (**tested**: three runs reach three drms).

Why `--interface` must be the pod IP: the drms registers `<interface>:<port>`. With `0.0.0.0` it registers
`<--host>:<port>` instead, which is task's own address.

The source has no registration expiry. If a drms dies without unregistering, task can still pick it: the
health-check client timeout is 1 second, and after a failure task logs `Failed to connect to drms client`,
puts the worker back in the queue and sleeps another second. The queue is local to task and a restart
clears it.

Run `mise run upstream-drms` after every Shyft image change. It observes an unreachable registration over
a few runs, reports timing, and checks the result of restarting task. The scale-down test's shorter positive
control establishes that its counter can see the message. A bounded run does not prove that registrations
never expire. Consult the source and logs if the message is absent. Expiry would not by itself make
interrupted computations safe.

On kind 1.37 with the `37.4.0-1.1` pin above, the 30 December 2026 run observed two failed connections in
three completed model runs. After restarting task, three more runs finished with no failed connection in
the new log window. The scale-down test also passed its separate positive log control.

The current source reports a failed run when the drms call fails and has no automatic retry. The checks
above do not exercise active-run failure, resubmission or partial output recovery.

Statistics (`drms_stats` in the run arguments) are written by the drms straight to dtss, at the address the
client put in `dtss_host_port`. That address must resolve from a drms pod, so it must be the core Service,
not `localhost` (**tested**: the model-run helm test reads the statistics back).

## Persistence checks

The kind persistence and existing-claim scenarios compare data before and after lifecycle changes, without
reseeding in between. Every covered service must return a non-empty fixture:

| Store | What is compared |
|---|---|
| task | Demo task identity, base model reference, labels, JSON and case records |
| rmd (`gcd/db`) | Catchment IDs and triangle vertices of the demo cells |
| parameter | Map keys, two Kirchner coefficients and precipitation scale |
| state | Cell identity and Kirchner discharge state |
| goal_function | Target IDs, catchment indexes and scaling factors |
| stm | One synthetic system and its market area's identity and JSON |
| dtss | Every stored time, ordered sample, axis bounds and point interpretation of the demo discharge and evaporation outputs |

Model IDs, names, creation or modification times and stored JSON from the six model services are also
compared. The dtss hashes describe series contents, excluding storage timestamps. Other fields and forcing
series remain outside coverage, as do numerical accuracy, power-loss durability and storage-loss recovery.

## The image

| | |
|---|---|
| User | Image config names `ci`; the chart uses numeric uid and gid 1000 to meet `runAsNonRoot` |
| Architecture | amd64 only |
| Python | Demo and service modules are under `/opt/shyft` |
| Demo code | `/opt/shyft/hydrology/demo/`: `fill_dummy_data.py`, `run_model.py`. The model-run test imports it |
| Tools | `bash`, `curl`, `timeout`. No `nc` |

It runs with a read-only root filesystem, no capabilities and any uid, as long as `/tmp` and the database
root are writable. `/tmp` is needed for `/tmp/shyft-hydro-app.log`, the error log that `logging_config.ini`
opens at start.

The Shyft 28 image that Sigma2's setup used is gone. A digest pin selects identical image bytes on pull
while the registry still serves that digest. It does not ensure image retention. Mirror images you depend on.

## Resource behaviour

- An idle service uses about 200 MiB. The core pod idles at about 1.7 GiB.
- Under the CI workload (the demo model, five model runs) every service peaked at 130–185 MiB, a drms at
  about 130 MiB and a helm test pod at about 140 MiB (historical cgroup `memory.peak`, Shyft 37.3, kind,
  2026-11-19). The chart's
  default memory limits (1 GiB, dstm 2 GiB, dtss 4 GiB, drms 2 GiB, test pods 512 MiB) leave room for that
  many times over; they are not production sizes.
- dtss and dstm each set a cache target of 10 GiB, and dtss an index cache of 4 GiB. They grow with use. A
  memory limit below that can get them killed under load.
- A drms uses every core it is given during a run and is idle otherwise.
- RocksDB preallocates its log files, so empty databases are not small: 0.2 GiB on a kind volume (btrfs),
  1.6 GiB on a tmpfs. Not measured on EBS or Azure disks.

## Looks wrong, is not

- `rocksdb: Error when reading /shyft-var/dtss/db/r/rdb_d dir NotFound` at dtss's first start: the directory
  does not exist yet, and dtss creates it.
- A line of dots in every log: each service prints one every 5 seconds.
- `Failed to register … connect timed out` once or twice in a drms log at install: task was not up yet.
