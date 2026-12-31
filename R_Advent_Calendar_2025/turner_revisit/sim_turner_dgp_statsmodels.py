"""
ITS Turner et al. (2021) revisit: statsmodels version.

Same design as sim_turner_dgp.py (blog graph comparison, Turner-aligned DGP
vs blog DGP), but estimators are statsmodels implementations:
  OLS / OLS+lag  : statsmodels.api.OLS
  IV             : statsmodels.sandbox.regression.gmm.IV2SLS (y_lag2 instrument)
  ARIMA(1,0,1)   : statsmodels.tsa.arima.model.ARIMA, exact ML

Run with uv:
  uv run python sim_turner_dgp_statsmodels.py
"""

import argparse
import warnings
from pathlib import Path

import numpy as np
import pandas as pd
import statsmodels.api as sm
from scipy.signal import lfilter
from statsmodels.sandbox.regression.gmm import IV2SLS
from statsmodels.tsa.arima.model import ARIMA

BETA = np.array([50.0, 0.5, -10.0, 1.0])  # baseline, trend, level, slope
PHI = 0.5        # AR(1) error coefficient
NOISE_SD = 0.3   # stationary SD of the AR(1) error
PARAMS = ["baseline", "trend", "level_change", "slope_change"]


def design(t_before: int, t_after: int) -> np.ndarray:
    """Blog coding: time_after = 1, 2, ... after intervention."""
    total = t_before + t_after
    time = np.arange(1, total + 1, dtype=float)
    intervention = np.r_[np.zeros(t_before), np.ones(t_after)]
    time_after = np.r_[np.zeros(t_before), np.arange(1, t_after + 1, dtype=float)]
    return np.c_[np.ones(total), time, intervention, time_after]


def gen_y(X: np.ndarray, y_rho: float, rng: np.random.Generator) -> np.ndarray:
    """One dataset. y_rho=0 is the Turner DGP; y_rho=0.5 is the blog DGP."""
    mu = X @ BETA
    total = len(mu)
    burn = 100 if y_rho != 0 else 0
    # Stationary AR(1) errors
    u = rng.normal(size=burn + total)
    u[0] *= NOISE_SD
    u[1:] *= NOISE_SD * np.sqrt(1 - PHI**2)
    eps = lfilter([1.0], [1.0, -PHI], u)
    if y_rho == 0:
        return mu + eps
    det = np.r_[np.repeat(BETA[0] * (1 - y_rho), burn), mu * (1 - y_rho)]
    y = np.empty(burn + total)
    prev = BETA[0] * (1 - y_rho)
    for i in range(burn + total):
        y[i] = det[i] + eps[i] + y_rho * prev
        prev = y[i]
    return y[burn:]


def estimate_all(y: np.ndarray, X: np.ndarray, include_arima: bool) -> dict:
    """Blog four methods for one dataset. Returns method -> 4 coefficients."""
    out = {}
    out["OLS"] = sm.OLS(y, X).fit().params
    out["OLS (Lag)"] = sm.OLS(y[1:], np.c_[X[1:], y[:-1]]).fit().params[:4]
    iv = IV2SLS(
        y[2:],
        np.c_[X[2:], y[1:-1]],   # endogenous regressor: y_lag1
        np.c_[X[2:], y[:-2]],    # instrument: y_lag2
    ).fit()
    out["IV"] = iv.params[:4]
    if include_arima:
        # Scale time variables by 1/100 for the optimizer. Without scaling,
        # time/time_after reach ~2000 and ARIMA optimisation stops at the
        # OLS coefficients with a much lower log-likelihood (checked
        # 2026-12-31: llf -391 unscaled vs -372 scaled at T=2080).
        exog = X[:, 1:].copy()
        exog[:, 0] /= 100  # time
        exog[:, 2] /= 100  # time_after
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            fit = ARIMA(y, exog=exog, order=(1, 0, 1), trend="c").fit()
        # params: const, exog coefficients, ar.L1, ma.L1, sigma2
        coef = fit.params[:4].copy()
        coef[1] /= 100  # trend, back to per-period units
        coef[3] /= 100  # slope change, back to per-period units
        out["ARIMA"] = coef
    return out


def run(reps: int, arima_reps: int, seed: int) -> pd.DataFrame:
    rng = np.random.default_rng(seed)
    rows = []
    for y_rho, dgp in [(0.0, "turner"), (0.5, "blog")]:
        for t_before in [50, 100, 200, 400, 800, 1600]:
            t_after = int(np.ceil(t_before * 0.3))
            X = design(t_before, t_after)
            for sim_id in range(reps):
                y = gen_y(X, y_rho, rng)
                est = estimate_all(y, X, include_arima=sim_id < arima_reps)
                for method, coef in est.items():
                    rows.append(
                        {
                            "dgp": dgp,
                            "y_rho": y_rho,
                            "t_total": t_before + t_after,
                            "sim_id": sim_id,
                            "method": method,
                            **dict(zip(PARAMS, coef)),
                        }
                    )
            print(f"done dgp={dgp} t_total={t_before + t_after}", flush=True)
    return pd.DataFrame(rows)


def summarize(results: pd.DataFrame) -> pd.DataFrame:
    long = results.melt(
        id_vars=["dgp", "y_rho", "t_total", "method"],
        value_vars=PARAMS,
        var_name="parameter",
        value_name="value",
    )
    return (
        long.groupby(["dgp", "y_rho", "t_total", "method", "parameter"])["value"]
        .agg(n="count", mean="mean", sd="std",
             q05=lambda s: s.quantile(0.05), q95=lambda s: s.quantile(0.95))
        .reset_index()
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--reps", type=int, default=500)
    parser.add_argument("--arima-reps", type=int, default=50)
    parser.add_argument("--seed", type=int, default=20261231)
    args = parser.parse_args()

    summary = summarize(run(args.reps, args.arima_reps, args.seed))
    out_dir = Path(__file__).parent / "output"
    out_dir.mkdir(exist_ok=True)
    out_path = out_dir / "statsmodels_graph_grid_summary.csv"
    summary.to_csv(out_path, index=False)
    print(f"saved {out_path}")
    level = summary[summary.parameter == "level_change"]
    print(
        level.pivot_table(
            index=["dgp", "t_total"], columns="method", values="mean"
        ).round(3)
    )


if __name__ == "__main__":
    main()
