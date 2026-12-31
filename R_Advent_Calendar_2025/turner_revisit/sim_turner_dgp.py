"""
RDiT/ITS revisit: blog graph comparison under a Turner et al. (2021)-aligned DGP.

Blog design retained (monte_carlo.R / module.R):
  baseline=50, trend=0.5, level_change=-10, slope_change=1.0,
  noise_sd=0.3 (stationary SD of the AR(1) error), ar_coef=0.5,
  t_after = ceil(0.3 * t_before), methods OLS / OLS+lag / IV(y_lag2) / ARMA(1,1)-error.

Only the DGP changes:
  blog:    y_t = rho*y_{t-1} + (1-rho)*mu_t + eps_t,  rho=0.5, eps AR(1) phi=0.5
  Turner:  y_t = mu_t + eps_t,                        eps AR(1) phi=0.5   (y_rho=0)
i.e. segmented mean model + AR(1) errors, as in Turner et al. (2021) Eq. (1)-(2).
Blog coding retained: time_after = 1,2,... after intervention, so the level
coefficient is the jump extrapolated to the boundary (first post obs effect
= level + slope). Turner coding uses (t - T_I), 0 at first post obs.

ARMA(1,1)-error regression is estimated by conditional sum of squares
(profile over phi, theta), an approximation to forecast::Arima ML.
R is not available in this environment; linear estimators are exact.
"""
import numpy as np
import pandas as pd
from scipy import stats
from scipy.optimize import minimize
from scipy.signal import lfilter
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from pathlib import Path

OUT = Path(__file__).parent
BETA = np.array([50.0, 0.5, -10.0, 1.0])
PARAMS = ["Baseline", "Trend", "Level Change", "Slope Change"]
METHODS = ["OLS", "OLS (Lag)", "IV", "ARIMA"]
COLORS = {"OLS": "#D55E00", "OLS (Lag)": "#E69F00", "ARIMA": "#56B4E9", "IV": "#009E73"}
PHI = 0.5
NOISE_SD = 0.3
RNG = np.random.default_rng(20261231)


def design(t_before: int, t_after: int) -> np.ndarray:
    T = t_before + t_after
    time = np.arange(1, T + 1, dtype=float)
    D = np.r_[np.zeros(t_before), np.ones(t_after)]
    ta = np.r_[np.zeros(t_before), np.arange(1, t_after + 1, dtype=float)]
    X = np.c_[np.ones(T), time, D, ta]
    return X


def gen_eps(reps: int, T: int, phi: float = PHI, sd: float = NOISE_SD, rng: np.random.Generator = RNG) -> np.ndarray:
    """Stationary AR(1) errors, stationary SD = sd. Shape (reps, T)."""
    u = rng.normal(size=(reps, T))
    u[:, 0] *= sd
    u[:, 1:] *= sd * np.sqrt(1 - phi**2)
    return lfilter([1.0], [1.0, -phi], u, axis=1)


def gen_y(X: np.ndarray, reps: int, y_rho: float = 0.0, rng: np.random.Generator = RNG) -> np.ndarray:
    mu = X @ BETA
    T = len(mu)
    if y_rho == 0.0:
        return mu + gen_eps(reps, T, rng=rng)
    burn = 100
    eps = gen_eps(reps, burn + T, rng=rng)
    det = np.r_[np.repeat(BETA[0] * (1 - y_rho), burn), mu * (1 - y_rho)]
    y = np.empty((reps, burn + T))
    prev = np.full(reps, BETA[0] * (1 - y_rho))
    for i in range(burn + T):
        y[:, i] = det[i] + eps[:, i] + y_rho * prev
        prev = y[:, i]
    return y[:, burn:]


def proj(X: np.ndarray) -> np.ndarray:
    return np.linalg.solve(X.T @ X, X.T)  # (p, T)


def linear_estimators(X: np.ndarray, Y: np.ndarray) -> dict:
    """OLS, lag-OLS, IV for all reps at once. Returns dict method -> (reps,4)."""
    out = {}
    out["OLS"] = Y @ proj(X).T
    # lag OLS, sample t>=2 (index 1:)
    Xs, Ys, Ylag = X[1:], Y[:, 1:], Y[:, :-1]
    P = proj(Xs)
    beta_s = Ys @ P.T
    delta = Ylag @ P.T                      # regress y_lag on X
    y_res = Ys - beta_s @ Xs.T
    lag_res = Ylag - delta @ Xs.T
    gamma = np.sum(lag_res * y_res, axis=1) / np.sum(lag_res**2, axis=1)
    out["OLS (Lag)"] = beta_s - gamma[:, None] * delta
    out["_gamma_lag"] = gamma
    # IV, sample t>=3, instrument y_lag2 for y_lag1
    Xs2, Ys2, Ylag1, Ylag2 = X[2:], Y[:, 2:], Y[:, 1:-1], Y[:, :-2]
    P2 = proj(Xs2)
    beta_s2 = Ys2 @ P2.T
    delta1 = Ylag1 @ P2.T
    delta2 = Ylag2 @ P2.T
    y_res2 = Ys2 - beta_s2 @ Xs2.T
    lag1_res = Ylag1 - delta1 @ Xs2.T
    lag2_res = Ylag2 - delta2 @ Xs2.T
    gamma_iv = np.sum(lag2_res * y_res2, axis=1) / np.sum(lag2_res * lag1_res, axis=1)
    out["IV"] = beta_s2 - gamma_iv[:, None] * delta1
    out["_gamma_iv"] = gamma_iv
    return out


def arma11_css(X: np.ndarray, y: np.ndarray) -> tuple:
    """ARMA(1,1)-error regression by conditional SS, profile over (phi, theta).
    Error e_t - phi e_{t-1} = u_t - theta u_{t-1} (theta sign free)."""
    V = np.c_[y, X]
    def ssr_and_beta(p):
        phi, theta = p
        if abs(phi) >= 0.98 or abs(theta) >= 0.98:
            return 1e12, None
        Z = lfilter([1.0, -phi], [1.0, -theta], V, axis=0)
        zy, ZX = Z[1:, 0], Z[1:, 1:]   # drop first (initial-condition) obs
        beta, *_ = np.linalg.lstsq(ZX, zy, rcond=None)
        r = zy - ZX @ beta
        return float(r @ r), beta
    best = None
    for start in [(0.5, 0.0), (0.0, 0.0), (0.8, 0.3)]:
        res = minimize(lambda p: ssr_and_beta(p)[0], start, method="Nelder-Mead",
                       options={"maxiter": 300, "xatol": 1e-4, "fatol": 1e-8})
        if best is None or res.fun < best.fun:
            best = res
    _, beta = ssr_and_beta(best.x)
    return beta, best.x


def run_graph_grid() -> pd.DataFrame:
    rows = []
    t_before_grid = [50, 100, 200, 400, 800, 1600]
    reps, reps_arma = 2000, 400
    for label, y_rho in [("turner", 0.0), ("blog", 0.5)]:
        for tb in t_before_grid:
            ta = int(np.ceil(0.3 * tb))
            X = design(tb, ta)
            Y = gen_y(X, reps, y_rho=y_rho)
            est = linear_estimators(X, Y)
            est["ARIMA"] = np.array([arma11_css(X, Y[i])[0] for i in range(reps_arma)])
            for m in METHODS:
                A = est[m]
                for j, par in enumerate(PARAMS):
                    v = A[:, j]
                    rows.append(dict(dgp=label, t_before=tb, t_after=ta, t_total=tb + ta,
                                     method=m, parameter=par, n=len(v),
                                     mean=v.mean(), sd=v.std(ddof=1),
                                     mcse_mean=v.std(ddof=1) / np.sqrt(len(v)),
                                     q05=np.quantile(v, 0.05), q95=np.quantile(v, 0.95)))
            print(label, tb, "level means:",
                  {m: round(float(est[m][:, 2].mean()), 3) for m in METHODS},
                  "gamma_lag", round(float(est["_gamma_lag"].mean()), 3),
                  "gamma_iv", round(float(est["_gamma_iv"].mean()), 3), flush=True)
    df = pd.DataFrame(rows)
    df.to_csv(OUT / "graph_grid_summary.csv", index=False)
    return df


def plot_graph(df: pd.DataFrame) -> None:
    sub = df[df.dgp == "turner"]
    fig, axes = plt.subplots(2, 2, figsize=(11, 7), sharex=True)
    for ax, par, true in zip(axes.ravel(), PARAMS, BETA):
        for m in METHODS:
            d = sub[(sub.parameter == par) & (sub.method == m)].sort_values("t_total")
            ax.plot(d.t_total, d["mean"], color=COLORS[m], lw=2, marker="o", ms=4, label=m)
            ax.fill_between(d.t_total, d.q05, d.q95, color=COLORS[m], alpha=0.18)
        ax.axhline(true, color="black", ls="--", lw=1)
        ax.set_xscale("log")
        ax.set_title(par)
        ax.grid(alpha=0.3)
    axes[0, 0].legend(loc="best", fontsize=9)
    fig.supxlabel("Total observations (t_before + ceil(0.3*t_before)), log scale")
    fig.supylabel("Estimate: mean (line), 5-95 percentile band")
    fig.suptitle("Turner-aligned DGP (y_rho=0, AR(1) error phi=0.5), blog parameters/methods\n"
                 "Dashed: true mean-model parameter", fontsize=11)
    fig.tight_layout()
    fig.savefig(OUT / "fig_blog_graph_turner_dgp.png", dpi=160)
    plt.close(fig)

    # Level-change side-by-side: blog DGP vs Turner DGP
    fig, axes = plt.subplots(1, 2, figsize=(11, 4.2), sharey=True)
    for ax, label, title in zip(axes, ["blog", "turner"],
                                ["Blog DGP: y_rho=0.5, phi=0.5",
                                 "Turner DGP: y_rho=0, phi=0.5"]):
        sub = df[(df.dgp == label) & (df.parameter == "Level Change")]
        for m in METHODS:
            d = sub[sub.method == m].sort_values("t_total")
            ax.plot(d.t_total, d["mean"], color=COLORS[m], lw=2, marker="o", ms=4, label=m)
            ax.fill_between(d.t_total, d.q05, d.q95, color=COLORS[m], alpha=0.18)
        ax.axhline(-10, color="black", ls="--", lw=1)
        ax.axhline(-5, color="gray", ls=":", lw=1)
        ax.text(63, -10.35, "mean-model level -10", fontsize=8)
        ax.text(63, -4.65, "scaled (1-rho)*(-10) = -5", fontsize=8)
        ax.set_xscale("log"); ax.set_xlim(60, 2300); ax.set_title(title); ax.grid(alpha=0.3)
        ax.set_xlabel("Total observations (log scale)")
    axes[0].set_ylabel("Level-change estimate")
    axes[0].legend(fontsize=9)
    fig.suptitle("Level change only: same estimators, DGP differs in outcome feedback")
    fig.tight_layout()
    fig.savefig(OUT / "fig_level_blog_vs_turner.png", dpi=160)
    plt.close(fig)


# ---------------- coverage under Turner proper ranges ----------------

def pw_transform(X: np.ndarray, Y: np.ndarray, rho: float) -> tuple:
    """Prais-Winsten transform. X (T,p) -> (T,p); Y (reps,T) -> (reps,T)."""
    Xt = X.copy(); Xt[0] *= np.sqrt(1 - rho**2); Xt[1:] = X[1:] - rho * X[:-1]
    Yt = Y.copy(); Yt[:, 0] *= np.sqrt(1 - rho**2); Yt[:, 1:] = Y[:, 1:] - rho * Y[:, :-1]
    return Xt, Yt


def coverage_run() -> pd.DataFrame:
    rows = []
    reps = 4000
    rho_grid = np.arange(-0.95, 0.951, 0.005)
    for N in [24, 48, 100]:
        tb = ta = N // 2
        X = design(tb, ta); T, p = X.shape
        Y = gen_y(X, reps, y_rho=0.0)
        XtX_inv = np.linalg.inv(X.T @ X)
        beta_ols = Y @ proj(X).T
        resid = Y - beta_ols @ X.T
        s2 = np.sum(resid**2, axis=1) / (T - p)
        tcrit = stats.t.ppf(0.975, T - p)
        ses = {}
        ses["OLS naive"] = np.sqrt(np.outer(s2, np.diag(XtX_inv)))
        # Newey-West lag 1, Bartlett weight 0.5, no df adjustment
        meat = np.einsum("ri,ij,ik->rjk", resid**2, X, X)
        cross = np.einsum("ri,ij,ik->rjk", resid[:, 1:] * resid[:, :-1], X[1:], X[:-1])
        meat = meat + 0.5 * (cross + np.transpose(cross, (0, 2, 1)))
        var_nw = np.einsum("ij,rjk,kl->ril", XtX_inv, meat, XtX_inv)
        ses["OLS Newey-West(1)"] = np.sqrt(np.diagonal(var_nw, axis1=1, axis2=2))
        betas = {"OLS naive": beta_ols, "OLS Newey-West(1)": beta_ols}
        rho_hat = {}
        # profile over rho grid: SSR and beta for every rho
        ssrs = np.empty((len(rho_grid), reps))
        betas_grid = np.empty((len(rho_grid), reps, p))
        logdet_xtx = np.empty(len(rho_grid))
        diag_inv = np.empty((len(rho_grid), p))
        for i, rho in enumerate(rho_grid):
            Xt, Yt = pw_transform(X, Y, rho)
            P = proj(Xt)
            b = Yt @ P.T
            r = Yt - b @ Xt.T
            ssrs[i] = np.sum(r**2, axis=1)
            betas_grid[i] = b
            XtX = Xt.T @ Xt
            logdet_xtx[i] = np.linalg.slogdet(XtX)[1]
            diag_inv[i] = np.diag(np.linalg.inv(XtX))
        # ML:  T*log SSR - log(1-rho^2) ; REML: (T-p)*log SSR - log(1-rho^2) + log|X'V^-1 X|
        obj_ml = T * np.log(ssrs) - np.log(1 - rho_grid**2)[:, None]
        obj_reml = (T - p) * np.log(ssrs) - np.log(1 - rho_grid**2)[:, None] + logdet_xtx[:, None]
        for name, obj, dfree in [("AR(1) ML (plug-in SE)", obj_ml, T),
                                 ("AR(1) REML (plug-in SE)", obj_reml, T - p)]:
            idx = np.argmin(obj, axis=0)
            rho_hat[name] = rho_grid[idx]
            betas[name] = betas_grid[idx, np.arange(reps)]
            ssr_sel = ssrs[idx, np.arange(reps)]
            ses[name] = np.sqrt((ssr_sel / dfree)[:, None] * diag_inv[idx])
        # feasible Prais-Winsten, rho iterated from OLS residuals
        rho_pw = np.sum(resid[:, 1:] * resid[:, :-1], axis=1) / np.sum(resid[:, :-1]**2, axis=1)
        for _ in range(20):
            rho_pw = np.clip(rho_pw, -0.95, 0.95)
            # group reps by rounded rho for transform (rho continuous; loop in chunks by unique rounded)
            b_new = np.empty_like(beta_ols); ssr_new = np.empty(reps); diag_new = np.empty((reps, p))
            for rv in np.unique(np.round(rho_pw, 3)):
                sel = np.round(rho_pw, 3) == rv
                Xt, Yt = pw_transform(X, Y[sel], rv)
                b = Yt @ proj(Xt).T
                b_new[sel] = b
                ssr_new[sel] = np.sum((Yt - b @ Xt.T)**2, axis=1)
                diag_new[sel] = np.diag(np.linalg.inv(Xt.T @ Xt))
            r_new = Y - b_new @ X.T
            rho_new = np.sum(r_new[:, 1:] * r_new[:, :-1], axis=1) / np.sum(r_new[:, :-1]**2, axis=1)
            if np.max(np.abs(rho_new - rho_pw)) < 1e-4:
                rho_pw = rho_new; break
            rho_pw = rho_new
        rho_hat["Prais-Winsten"] = np.clip(rho_pw, -0.95, 0.95)
        betas["Prais-Winsten"] = b_new
        ses["Prais-Winsten"] = np.sqrt((ssr_new / (T - p))[:, None] * diag_new)
        for name in betas:
            for j, par in [(2, "Level Change"), (3, "Slope Change")]:
                est, se = betas[name][:, j], ses[name][:, j]
                cover = np.mean(np.abs(est - BETA[j]) <= tcrit * se)
                rows.append(dict(N=N, method=name, parameter=par, reps=reps,
                                 bias=est.mean() - BETA[j], emp_sd=est.std(ddof=1),
                                 mean_se=se.mean(), coverage95=cover,
                                 mcse_coverage=np.sqrt(cover * (1 - cover) / reps),
                                 mean_rho_hat=(rho_hat[name].mean() if name in rho_hat else np.nan)))
        print("coverage N", N, "done", flush=True)
    df = pd.DataFrame(rows)
    df.to_csv(OUT / "coverage_summary.csv", index=False)
    return df


if __name__ == "__main__":
    df = run_graph_grid()
    plot_graph(df)
    cov = coverage_run()
    pd.set_option("display.width", 200)
    print(df[(df.parameter == "Level Change")].to_string(index=False))
    print(cov.to_string(index=False))
