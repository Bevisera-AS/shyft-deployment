"""Two writes for disposable kind fixtures, separate from the read-only comparison."""

import math
import sys

from shyft.energy_market.stm import MarketArea, StmSystem
from shyft.time_series import ModelInfo, TimeSeries, TsVector, shyft_url, time

from hydrology.service.config import HydroServiceConfig

cfg = HydroServiceConfig()

if sys.argv[1] == "seed-stm":
    name = "persistence-fixture"
    system = StmSystem(uid=0, name=name, json='{"fixture":true}')
    system.market_areas.append(MarketArea(1, "Demo market area", '{"country":"NO"}', system))
    mid = cfg.stm.client().store_model(system, ModelInfo(id=0, name=name, created=time.now(), json="{}"))
    assert mid > 0, "could not store the STM persistence fixture"
elif sys.argv[1] == "swap-discharge":
    task = cfg.task.client()
    task_id = next(model.id for model in task.get_model_infos(mids=[]) if model.name == "nea-run")
    case = min(c.id for c in task.read_model(mid=task_id).cases)
    url = shyft_url("r", f"hydrology/{task_id}_{case}_1.discharge")
    dtss = cfg.dtss.client()
    period = dtss.get_ts_info(url).data_period
    series = dtss.evaluate(TsVector([TimeSeries(url)]), period)[0]
    values = list(map(float, series.values))
    original_sum = math.fsum(values)
    other = next(i for i, value in enumerate(values) if value != values[0])
    values[0], values[other] = values[other], values[0]
    assert math.fsum(values) == original_sum, "the control must keep the sum"
    changed = TimeSeries(series.time_axis, fill_value=0.0, point_fx=series.point_interpretation())
    for i, value in enumerate(values):
        changed.set(i, value)
    dtss.store_ts(TsVector([TimeSeries(url, changed)]))
    actual = dtss.evaluate(TsVector([TimeSeries(url)]), period)[0]
    assert list(actual.values) == values, "the stored series did not reflect the control's swap"
else:
    raise ValueError(f"unknown persistence fixture operation {sys.argv[1]!r}")
