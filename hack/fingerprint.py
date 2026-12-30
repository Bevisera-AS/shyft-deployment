"""Read representative records from every persistent Shyft service in a seeded kind test."""

import hashlib
import json
import math

from shyft.time_series import TimeSeries, TsVector, shyft_url

from hydrology.service.config import HydroServiceConfig


def model_infos(client, service):
    infos = sorted(client.get_model_infos(mids=[]), key=lambda item: item.id)
    assert infos, f"no model info in {service}: seed the demo before checking persistence"
    # ID identifies the stored object. Model names, creation/modification times and JSON are persisted
    # metadata. These reads should not touch them. Keep the JSON as stored, including an empty string.
    return [[item.id, item.name, float(item.created), item.json] for item in infos]


def series_fingerprint(client, url):
    info = client.get_ts_info(url)
    assert info.exists, f"missing stored time series {url}"
    series = client.evaluate(TsVector([TimeSeries(url)]), info.data_period)[0]
    assert len(series) >= 30 * 24, f"incomplete model output at {url}: {len(series)} samples"
    points = [(float(series.time(i)), float(value)) for i, value in enumerate(series.values)]
    assert all(math.isfinite(t) and math.isfinite(v) for t, v in points), url
    # Every ordered point, the end boundary and point interpretation define the sampled series.
    # The storage timestamp of a series is not part of its sampled values or time axis.
    content = {
        "points": points,
        "bounds": [float(info.data_period.start), float(info.data_period.end)],
        "end": float(series.total_period().end),
        "step": float(info.delta_t),
        "calendar": info.olson_tz_id,
        "point_fx": int(info.point_fx),
    }
    return hashlib.sha256(json.dumps(content, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


cfg = HydroServiceConfig()
clients = {name: getattr(cfg, name).client() for name in ("task", "rmd", "parameter", "state", "stm", "goal_function")}
metadata = {name: model_infos(client, name) for name, client in clients.items()}

tasks = {item[1]: item[0] for item in metadata["task"]}
assert "nea-run" in tasks, "no demo task: run the model-run test first"
task_id = tasks["nea-run"]
task = clients["task"].read_model(mid=task_id)
cases = sorted(task.cases, key=lambda case: case.id)
assert cases, "the demo task has no cases: run the model-run test first"

rmd = clients["rmd"].read_model(mid=metadata["rmd"][0][0])
cells = [[cell.catchment_id(), [(p.x, p.y, p.z) for p in cell.vertexes()]] for cell in rmd.geo_cell_data]
assert cells and all(vertices for _, vertices in cells), "no demo cell geometry"

parameters = {}
for mid, *_ in metadata["parameter"]:
    parameter = clients["parameter"].read_model(mid=mid)
    parameters[mid] = sorted((key, p.kirchner.c1, p.kirchner.c2, p.p_corr.scale_factor)
                             for key, p in parameter.parameters.items())
    assert parameters[mid], f"parameter model {mid} has no entries"

states = {}
for mid, *_ in metadata["state"]:
    state = clients["state"].read_model(mid=mid)
    states[mid] = [(s.id.cid, s.id.x, s.id.y, s.id.area, s.state.kirchner.q) for s in state.states]
    assert states[mid], f"state model {mid} has no persisted cell states"

goal = clients["goal_function"].read_model(mid=metadata["goal_function"][0][0])
goals = [(g.uid, list(g.catchment_indexes), g.scale_factor, g.s_r, g.s_a, g.s_b) for g in goal.goal_functions]
assert goals, "no demo goal function payload"

stm_id = next((item[0] for item in metadata["stm"] if item[1] == "persistence-fixture"), None)
assert stm_id is not None, "no STM persistence fixture"
system = clients["stm"].read_model(mid=stm_id)
market_areas = [(area.id, area.name, area.json) for area in system.market_areas]
assert market_areas, "no STM market area payload"

dtss = cfg.dtss.client()
discharge, evaporation = {}, {}
for case in cases:
    discharge[case.id] = series_fingerprint(dtss, shyft_url("r", f"hydrology/{task_id}_{case.id}_1.discharge"))
    evaporation[case.id] = series_fingerprint(dtss, shyft_url("r", f"hydrology/nea-run/t{task_id}/c{case.id}/evap.output"))

print(json.dumps({
    "metadata": metadata,
    "task": [task.id, task.name, task.task_name, task.json, list(task.labels),
             task.base_model.host, task.base_model.port_num, task.base_model.model_key],
    "cases": [[c.id, c.name, float(c.created), c.json, list(c.labels)] for c in cases],
    "rmd": cells,
    "parameter": parameters,
    "state": states,
    "goal_function": goals,
    "stm": [system.id, system.name, system.json, market_areas],
    "discharge": discharge,
    "evaporation": evaporation,
}, sort_keys=True, allow_nan=False))
