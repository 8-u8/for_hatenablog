# init
library(showtext)
font_add_google("Noto Sans JP", "noto")
showtext_auto()

#' 分断時系列デザインを想定した時系列データを生成する
#'
#' @param t_before 介入前の観測数
#' @param t_after 介入後の観測数
#' @param baseline ベースライン
#' @param trend トレンド
#' @param level_change 介入による水準変化
#' @param slope_change 介入による傾き変化
#' @param noise_sd ノイズの標準偏差
#' @param y_rho yの自己回帰パラメータ（0-1の範囲）
#' @param ar_coef 自己回帰係数（ARモデル用、0-1の範囲）
#' @param seed 乱数シード
#' @param time_after_start 介入後の時間変数の開始値。ブログの符号化は1、
#'   Turner et al. (2021) の (t - T_I) 型の符号化は0
#'
#' @return data.frame 時系列データ（time, y, intervention列を含む）
#'
#' @examples
#' # 基本的な使用例
#' data <- simulate_its_data(t_before = 20, t_after = 20, level_change = 5)
#' plot(data$time, data$y, type = "b")
#' abline(v = 20.5, col = "red", lty = 2)
#'
simulate_its_data <- function(t_before = 20,
                              t_after = 20,
                              baseline = 50,
                              trend = 0.5,
                              level_change = 10,
                              slope_change = 0,
                              noise_sd = 3,
                              y_rho = 0,
                              ar_coef = 0,
                              seed = NULL,
                              time_after_start = 1) {
  # 乱数シード設定
  if (!is.null(seed)) {
    set.seed(seed)
  }

  # 総観測数
  t_total <- t_before + t_after

  # 時間変数
  time <- 1:t_total

  # 介入ダミー変数（0: 介入前, 1: 介入後）
  intervention <- c(rep(0, t_before), rep(1, t_after))

  # 介入後の時間変数（介入前は0、介入後は time_after_start から1刻み）
  time_after <- c(
    rep(0, t_before),
    time_after_start + seq_len(t_after) - 1
  )

  # 決定論的な部分（トレンド + 介入効果）
  deterministic <- baseline +
    trend * time +
    level_change * intervention +
    slope_change * time_after

  # ノイズ生成
  # ar_coef: 誤差項の自己回帰係数
  # y_rho: 観測値yのラグ項の係数（内生的フィードバック）

  if (ar_coef == 0) {
    # 独立なノイズ
    epsilon <- rnorm(t_total, mean = 0, sd = noise_sd)
  } else {
    # AR(1)ノイズ
    epsilon <- numeric(t_total)
    epsilon[1] <- rnorm(1, mean = 0, sd = noise_sd)
    for (i in 2:t_total) {
      epsilon[i] <- ar_coef * epsilon[i - 1] +
        rnorm(1, mean = 0, sd = noise_sd * sqrt(1 - ar_coef^2))
    }
  }

  # 観測値の生成（y_rhoによる内生的フィードバック）
  if (y_rho == 0) {
    # フィードバックなし
    y <- deterministic + epsilon
  } else {
    # フィードバックあり: バーンイン期間を追加して定常状態から開始
    burnin <- 100 # バーンイン期間

    # バーンイン期間中は固定値でトレンドなし
    # AR(1)過程の定常状態: E[y] = E[μ]/(1-ρ)
    # 実データ期間でE[y]≈baselineにするため、決定論的部分を(1-ρ)でスケーリング
    deterministic_burnin <- rep(baseline * (1 - y_rho), burnin)
    deterministic_scaled <- deterministic * (1 - y_rho)
    deterministic_extended <- c(deterministic_burnin, deterministic_scaled)

    # バーンイン期間のノイズを追加
    if (ar_coef == 0) {
      epsilon_burnin <- rnorm(burnin, mean = 0, sd = noise_sd)
    } else {
      # AR(1)ノイズもバーンイン期間分生成
      epsilon_burnin <- numeric(burnin)
      epsilon_burnin[1] <- rnorm(1, mean = 0, sd = noise_sd)
      for (i in 2:burnin) {
        epsilon_burnin[i] <- ar_coef * epsilon_burnin[i - 1] +
          rnorm(1, mean = 0, sd = noise_sd * sqrt(1 - ar_coef^2))
      }
    }
    epsilon_extended <- c(epsilon_burnin, epsilon)

    # AR(1)過程を生成: y_t = deterministic_t + epsilon_t + y_rho * y_{t-1}
    # ベクトル化: stats::filter()でAR(1)過程を生成（dplyr::filter()との衝突回避）
    # 初期値も(1-y_rho)で調整して定常状態から開始
    y_extended <- as.numeric(stats::filter(
      deterministic_extended + epsilon_extended,
      filter = y_rho,
      method = "recursive",
      init = baseline * (1 - y_rho)
    ))

    # バーンイン期間を捨てる
    y <- y_extended[(burnin + 1):(t_total + burnin)]
  }

  # データフレーム作成
  data <- data.frame(
    time = time,
    y = y,
    intervention = intervention,
    time_after = time_after
  )

  data
}


#' シミュレーションデータの可視化関数
#'
#' @param data simulate_its_data()で生成されたデータフレーム
#' @param title プロットのタイトル
#'
#' @return ggplot2オブジェクト
#'
visualize_its_data <- function(data, title = "Interrupted Time Series Data") {
  if (!requireNamespace("ggplot2", quietly = TRUE)) {
    stop("ggplot2パッケージが必要です。install.packages('ggplot2')で入れてください")
  }

  # 介入時点を特定
  intervention_point <- max(data$time[data$intervention == 0]) + 0.5

  # プロット作成
  p <- ggplot2::ggplot(
    data = data,
    ggplot2::aes(x = time, y = y)
  ) +
    ggplot2::geom_point(ggplot2::aes(color = factor(intervention)), size = 2) +
    ggplot2::geom_line(alpha = 0.5) +
    ggplot2::geom_vline(
      xintercept = intervention_point,
      linetype = "dashed",
      color = "red",
      linewidth = 1
    ) +
    ggplot2::scale_color_manual(
      values = c("0" = "blue", "1" = "orange"),
      labels = c("介入前", "介入後"),
      name = ""
    ) +
    ggplot2::labs(
      title = title,
      x = "時間",
      y = "観測値"
    ) +
    ggplot2::theme_minimal() +
    ggplot2::theme(legend.position = "top")

  p
}

#' モンテカルロシミュレーションの実行関数
#'
#' @param t_before 介入前の観測数
#' @param n_sim シミュレーション回数
#' @param true_params 真のパラメータのリスト
#'
#' @return data.frame 推定結果
#'
run_monte_carlo <- function(t_before, n_sim = 100, true_params) {
  t_after <- ceiling(t_before * 0.3)

  results <- purrr::map_dfr(1:n_sim, function(sim_id) {
    # パラメータをランダムに変動させる
    if (is.null(true_params$y_rho)) {
      y_rho <- runif(1, 0, 0.5)
    } else {
      y_rho <- true_params$y_rho
    }
    if (is.null(true_params$ar_coef)) {
      ar_coef <- runif(1, 0, 0.5)
    } else {
      ar_coef <- true_params$ar_coef
    }
    if (is.null(true_params$noise_sd)) {
      noise_sd <- runif(1, 0.5, 1)
    } else {
      noise_sd <- true_params$noise_sd
    }

    # データ生成
    data <- simulate_its_data(
      t_before = t_before,
      t_after = t_after,
      baseline = true_params$baseline,
      trend = true_params$trend,
      level_change = true_params$level_change,
      slope_change = true_params$slope_change,
      noise_sd = noise_sd,
      y_rho = y_rho,
      ar_coef = ar_coef,
      seed = sim_id * t_before
    ) |>
      dplyr::mutate(
        y_lag1 = dplyr::lag(y, 1),
        y_lag2 = dplyr::lag(y, 2)
      )

    # OLS推定
    ols_model <- lm(y ~ time + intervention + time_after, data = data)
    ols_coef <- coef(ols_model)
    names(ols_coef) <- c("baseline", "trend", "level_change", "slope_change")

    # OLS推定（ラグ項追加）
    ols_lag_model <- lm(
      y ~ time + intervention + time_after + y_lag1,
      data = data
    )
    ols_lag_coef <- coef(ols_lag_model)[
      c("(Intercept)", "time", "intervention", "time_after")
    ]
    names(ols_lag_coef) <- c(
      "baseline", "trend", "level_change",
      "slope_change"
    )

    # ARIMA推定（外生変数付き）
    # 変数を事前に初期化（スコープ問題を回避）
    arima_baseline <- NA
    arima_trend <- NA
    arima_level <- NA
    arima_slope <- NA

    tryCatch(
      {
        arima_model <- forecast::Arima(
          data$y,
          xreg = cbind(data$time, data$intervention, data$time_after),
          method = "ML",
          order = c(1, 0, 1) # AR(1)
        )
        arima_coef <- arima_model$coef
        # 外生変数の係数を抽出（名前が異なる場合があるので柔軟に対応）
        arima_baseline <- arima_coef[grepl(
          "intercept|Intercept", names(arima_coef)
        )][1]
        arima_trend <- arima_coef[grepl(
          "time|xreg1",
          names(arima_coef)
        )][1]
        arima_level <- arima_coef[grepl(
          "intervention|xreg2",
          names(arima_coef)
        )][1]
        arima_slope <- arima_coef[grepl(
          "time_after|xreg3",
          names(arima_coef)
        )][1]
      },
      error = function(e) {
        # エラー時はすでにNAで初期化済み
        NULL
      }
    )

    # 操作変数法（IVモデル）
    # 介入ダミーを操作変数として使用
    tryCatch(
      {
        iv_model <- ivreg::ivreg(
          y ~ time + intervention + time_after + y_lag1 |
            time + intervention + time_after + y_lag2,
          data = data, method = "OLS"
        )
        iv_coef <- coef(iv_model)[
          c("(Intercept)", "time", "intervention", "time_after")
        ]
        names(iv_coef) <- c("baseline", "trend", "level_change", "slope_change")
      },
      error = function(e) {
        iv_coef <- c(
          baseline = NA,
          trend = NA,
          level_change = NA,
          slope_change = NA
        )
      }
    )

    # 結果を返す
    data.frame(
      sim_id = sim_id,
      t_before = t_before,
      t_total = t_before + t_after,
      method = c("OLS", "OLS (Lag)", "ARIMA", "IV"),
      baseline = c(
        ols_coef[["baseline"]],
        ols_lag_coef[["baseline"]],
        arima_baseline,
        iv_coef[["baseline"]]
      ),
      trend = c(
        ols_coef[["trend"]],
        ols_lag_coef[["trend"]],
        arima_trend,
        iv_coef[["trend"]]
      ),
      level_change = c(
        ols_coef[["level_change"]],
        ols_lag_coef[["level_change"]],
        arima_level,
        iv_coef[["level_change"]]
      ),
      slope_change = c(
        ols_coef[["slope_change"]],
        ols_lag_coef[["slope_change"]],
        arima_slope,
        iv_coef[["slope_change"]]
      )
    )
  })

  results
}

#' シミュレーション結果の集約関数
#'
#' @param results run_monte_carlo()の結果
#'
#' @return data.frame 平均値と標準誤差
#'
summarize_results <- function(results) {
  results |>
    dplyr::group_by(t_total, method) |>
    dplyr::summarise(
      baseline_mean = mean(baseline, na.rm = TRUE),
      baseline_se = sd(baseline, na.rm = TRUE),
      baseline_lower = quantile(baseline, 0.05, na.rm = TRUE),
      baseline_upper = quantile(baseline, 0.95, na.rm = TRUE),
      trend_mean = mean(trend, na.rm = TRUE),
      trend_se = sd(trend, na.rm = TRUE),
      trend_lower = quantile(trend, 0.05, na.rm = TRUE),
      trend_upper = quantile(trend, 0.95, na.rm = TRUE),
      level_change_mean = mean(level_change, na.rm = TRUE),
      level_change_se = sd(level_change, na.rm = TRUE),
      level_change_lower = quantile(level_change, 0.05, na.rm = TRUE),
      level_change_upper = quantile(level_change, 0.95, na.rm = TRUE),
      slope_change_mean = mean(slope_change, na.rm = TRUE),
      slope_change_se = sd(slope_change, na.rm = TRUE),
      slope_change_lower = quantile(slope_change, 0.05, na.rm = TRUE),
      slope_change_upper = quantile(slope_change, 0.95, na.rm = TRUE),
      .groups = "drop"
    )
}

#' 結果の可視化関数
#'
#' @param summary_df summarize_results()の結果
#' @param true_params 真のパラメータ
#' @param y_rho 観測値のAR(1)係数（データ生成時に使用した値）
#'
#' @return ggplot2オブジェクト
#'
plot_monte_carlo_results <- function(summary_df, true_params, y_rho = 0) {
  # データをlong形式に変換
  plot_data <- summary_df |>
    tidyr::pivot_longer(
      cols = -c(t_total, method),
      names_to = c("parameter", ".value"),
      names_pattern = "(.+)_(mean|se|lower|upper)"
    ) |>
    dplyr::mutate(
      parameter = dplyr::case_when(
        parameter == "baseline" ~ "Baseline",
        parameter == "trend" ~ "Trend",
        parameter == "level_change" ~ "Level Change",
        parameter == "slope_change" ~ "Slope Change"
      ),
      parameter = factor(parameter,
        levels = c("Baseline", "Trend", "Level Change", "Slope Change")
      )
    )

  # 真の値を追加
  # データ生成時に (1-y_rho) でスケーリングしているため、真の値もスケーリング
  # OLS(Lag), ARIMA, IV は即時効果 = parameter * (1-y_rho) を推定
  true_values <- data.frame(
    parameter = factor(c("Baseline", "Trend", "Level Change", "Slope Change"),
      levels = c("Baseline", "Trend", "Level Change", "Slope Change")
    ),
    true_value = c(
      true_params$baseline * (1 - y_rho),
      true_params$trend * (1 - y_rho),
      true_params$level_change * (1 - y_rho),
      true_params$slope_change * (1 - y_rho)
    )
  )

  # プロット作成
  # 真の値の周辺に範囲を制限（±30%または絶対値で±5のどちらか大きい方）
  y_limits <- true_values |>
    dplyr::mutate(
      range = pmax(abs(true_value) * 1.5, 0.75),
      y_min = true_value - range,
      y_max = true_value + range
    )

  # 各パラメータの表示範囲内にデータをクリップ
  plot_data_clipped <- plot_data |>
    dplyr::left_join(
      y_limits |> dplyr::select(parameter, y_min, y_max),
      by = "parameter"
    ) |>
    dplyr::mutate(
      mean = pmax(pmin(mean, y_max), y_min),
      lower = pmax(pmin(lower, y_max), y_min),
      upper = pmax(pmin(upper, y_max), y_min)
    )

  p <- ggplot2::ggplot(
    plot_data_clipped,
    ggplot2::aes(
      x = t_total,
      y = mean,
      color = method,
      fill = method
    )
  ) +
    ggplot2::geom_ribbon(
      ggplot2::aes(ymin = lower, ymax = upper),
      alpha = 0.2, color = NA
    ) +
    ggplot2::geom_line(linewidth = 1) +
    ggplot2::geom_hline(
      data = true_values, ggplot2::aes(yintercept = true_value),
      linetype = "dashed", color = "black", linewidth = 0.8
    ) +
    ggplot2::facet_wrap(~parameter, scales = "free_y", ncol = 2) +
    ggplot2::geom_blank(
      data = y_limits,
      ggplot2::aes(x = min(plot_data$t_total), y = y_min),
      inherit.aes = FALSE
    ) +
    ggplot2::geom_blank(
      data = y_limits,
      ggplot2::aes(x = min(plot_data$t_total), y = y_max),
      inherit.aes = FALSE
    ) +
    ggplot2::scale_color_manual(
      values = c(
        "OLS" = "#D55E00",
        "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9",
        "IV" = "#009E73"
      )
    ) +
    ggplot2::scale_fill_manual(
      values = c(
        "OLS" = "#D55E00",
        "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9",
        "IV" = "#009E73"
      )
    ) +
    ggplot2::labs(
      title = "パラメータ推定結果",
      subtitle = sprintf(
        "実線: 推定値の平均, 帯: 5%%tile~95%%tile, 破線: 真の値 (y_rho=%.2f でスケーリング済)",
        y_rho
      ),
      x = "総観測数 (t_total)",
      y = "推定値",
      color = "推定方法",
      fill = "推定方法"
    ) +
    ggplot2::theme_minimal(base_family = "noto") +
    ggplot2::theme(
      legend.position = "top",
      strip.text = ggplot2::element_text(size = 14, face = "bold"),
      plot.title = ggplot2::element_text(size = 16, face = "bold")
    )

  p
}


# ---------------------------------------------------------------------------
# Turner et al. (2021) 再訪用（2026-12-31追加）
#
# Python版 turner_revisit/sim_turner_dgp.py に対応するR実装。
# - グラフ比較: ブログの4方法（OLS / ラグ付きOLS / IV / ARIMA(1,0,1)）を、
#   Turner型DGP（y_rho = 0、AR(1)誤差のみ）とブログ型DGP（y_rho = 0.5）で比べる
# - 被覆率: 介入前後同数で、OLS素朴 / Newey-West(1) / Prais-Winsten /
#   AR(1)誤差ML / AR(1)誤差REML の標準誤差と95%区間被覆率を比べる
#
# Python版との差異:
# - ARIMAは forecast::Arima の最尤推定（Python版は条件付き二乗和による近似）
# - AR(1)誤差ML/REMLは rho のプロファイル目的関数を optimize() で最小化する
#   （Python版は rho のグリッド探索。目的関数と plug-in 標準誤差の定義は同じ）
# - 乱数列は言語間で一致しないため、数値はモンテカルロ誤差の範囲で対応する
# 必要なパッケージ: ggplot2, dplyr, tidyr, purrr（tidyverse）, forecast, ivreg
# ---------------------------------------------------------------------------

#' ブログの4方法でITSパラメータを推定する
#'
#' @param data simulate_its_data() の出力
#' @param include_arima ARIMA(1,0,1)誤差回帰も推定するか
#' @param arima_order forecast::Arima の order。Turner型のAR(1)誤差なら c(1,0,0)
#' @return data.frame（method, baseline, trend, level_change, slope_change, gamma_lag）
#'
estimate_its_blog_methods <- function(data,
                                      include_arima = TRUE,
                                      arima_order = c(1, 0, 1)) {
  data$y_lag1 <- dplyr::lag(data$y, 1)
  data$y_lag2 <- dplyr::lag(data$y, 2)

  pick <- function(coef_vec) {
    c(
      baseline = unname(coef_vec[["(Intercept)"]]),
      trend = unname(coef_vec[["time"]]),
      level_change = unname(coef_vec[["intervention"]]),
      slope_change = unname(coef_vec[["time_after"]])
    )
  }

  ols_coef <- pick(coef(lm(
    y ~ time + intervention + time_after,
    data = data
  )))

  lag_model <- lm(
    y ~ time + intervention + time_after + y_lag1,
    data = data
  )
  lag_coef <- pick(coef(lag_model))
  gamma_lag <- unname(coef(lag_model)[["y_lag1"]])

  iv_result <- tryCatch(
    {
      iv_model <- ivreg::ivreg(
        y ~ time + intervention + time_after + y_lag1 |
          time + intervention + time_after + y_lag2,
        data = data, method = "OLS"
      )
      list(
        coef = pick(coef(iv_model)),
        gamma = unname(coef(iv_model)[["y_lag1"]])
      )
    },
    error = function(e) {
      list(
        coef = c(
          baseline = NA_real_, trend = NA_real_,
          level_change = NA_real_, slope_change = NA_real_
        ),
        gamma = NA_real_
      )
    }
  )

  methods <- c("OLS", "OLS (Lag)", "IV")
  coefs <- list(ols_coef, lag_coef, iv_result$coef)
  gammas <- c(NA_real_, gamma_lag, iv_result$gamma)

  if (include_arima) {
    arima_coef <- tryCatch(
      {
        xreg <- cbind(
          time = data$time,
          intervention = data$intervention,
          time_after = data$time_after
        )
        arima_model <- forecast::Arima(
          data$y,
          xreg = xreg,
          method = "ML",
          order = arima_order
        )
        cf <- arima_model$coef
        pick_arima <- function(name, fallback) {
          if (name %in% names(cf)) {
            unname(cf[[name]])
          } else {
            unname(cf[[fallback]])
          }
        }
        c(
          baseline = unname(cf[grepl("intercept|Intercept", names(cf))][1]),
          trend = pick_arima("time", "xreg1"),
          level_change = pick_arima("intervention", "xreg2"),
          slope_change = pick_arima("time_after", "xreg3")
        )
      },
      error = function(e) {
        c(
          baseline = NA_real_, trend = NA_real_,
          level_change = NA_real_, slope_change = NA_real_
        )
      }
    )
    methods <- c(methods, "ARIMA")
    coefs <- c(coefs, list(arima_coef))
    gammas <- c(gammas, NA_real_)
  }

  data.frame(
    method = methods,
    baseline = vapply(coefs, function(v) v[["baseline"]], numeric(1)),
    trend = vapply(coefs, function(v) v[["trend"]], numeric(1)),
    level_change = vapply(coefs, function(v) v[["level_change"]], numeric(1)),
    slope_change = vapply(coefs, function(v) v[["slope_change"]], numeric(1)),
    gamma_lag = gammas,
    stringsAsFactors = FALSE
  )
}

#' グラフ比較用モンテカルロ（介入後は介入前の30%）
#'
#' @param t_before_grid 介入前観測数の格子
#' @param n_sim 線形推定量（OLS/ラグ付きOLS/IV）の反復数
#' @param n_sim_arima ARIMAを推定する反復数（先頭の反復のみ）
#' @param true_params baseline, trend, level_change, slope_change,
#'   ar_coef, noise_sd を含むリスト
#' @param y_rho 結果変数のフィードバック係数。Turner型は0、ブログ型は0.5
#' @param seed 乱数シードの起点
#' @return data.frame（y_rho, t_before, t_after, t_total, sim_id, method, 各係数）
#'
run_its_graph_grid <- function(t_before_grid = c(50, 100, 200, 400, 800, 1600),
                               n_sim = 2000,
                               n_sim_arima = 400,
                               true_params,
                               y_rho = 0,
                               seed = 20261231) {
  purrr::map_dfr(t_before_grid, function(t_before) {
    t_after <- ceiling(t_before * 0.3)
    purrr::map_dfr(seq_len(n_sim), function(sim_id) {
      data <- simulate_its_data(
        t_before = t_before,
        t_after = t_after,
        baseline = true_params$baseline,
        trend = true_params$trend,
        level_change = true_params$level_change,
        slope_change = true_params$slope_change,
        noise_sd = true_params$noise_sd,
        y_rho = y_rho,
        ar_coef = true_params$ar_coef,
        seed = seed + t_before * 10000 + sim_id
      )
      est <- estimate_its_blog_methods(
        data,
        include_arima = sim_id <= n_sim_arima
      )
      data.frame(
        y_rho = y_rho,
        t_before = t_before,
        t_after = t_after,
        t_total = t_before + t_after,
        sim_id = sim_id,
        est,
        stringsAsFactors = FALSE
      )
    })
  })
}

#' グラフ比較結果の集約（平均、標準偏差、5-95パーセンタイル）
#'
#' @param results run_its_graph_grid() の出力（複数DGPを bind_rows したものでもよい）
#' @return data.frame（y_rho, t_total, method, parameter, n, mean, sd, q05, q95）
#'
summarize_its_graph_grid <- function(results) {
  results |>
    tidyr::pivot_longer(
      cols = c(baseline, trend, level_change, slope_change),
      names_to = "parameter",
      values_to = "value"
    ) |>
    dplyr::group_by(y_rho, t_total, method, parameter) |>
    dplyr::summarise(
      n = sum(!is.na(value)),
      mean = mean(value, na.rm = TRUE),
      sd = sd(value, na.rm = TRUE),
      q05 = quantile(value, 0.05, na.rm = TRUE, names = FALSE),
      q95 = quantile(value, 0.95, na.rm = TRUE, names = FALSE),
      .groups = "drop"
    )
}

#' Turner型DGPの4パネルグラフ（ブログ形式、横軸は対数）
#'
#' @param summary_df summarize_its_graph_grid() の出力
#' @param true_params 真のパラメータのリスト
#' @param y_rho_value 描画するDGPの y_rho
#' @return ggplot2オブジェクト
#'
plot_its_graph_grid <- function(summary_df, true_params, y_rho_value = 0) {
  plot_data <- summary_df |>
    dplyr::filter(y_rho == y_rho_value) |>
    dplyr::mutate(
      parameter = factor(
        dplyr::case_when(
          parameter == "baseline" ~ "Baseline",
          parameter == "trend" ~ "Trend",
          parameter == "level_change" ~ "Level Change",
          parameter == "slope_change" ~ "Slope Change"
        ),
        levels = c("Baseline", "Trend", "Level Change", "Slope Change")
      ),
      method = factor(
        method,
        levels = c("OLS", "OLS (Lag)", "IV", "ARIMA")
      )
    )

  # y_rho = 0 では平均モデルのパラメータ自体が真値。
  # y_rho > 0 の場合はブログと同じく (1 - y_rho) 倍を破線にする。
  scale_factor <- 1 - y_rho_value
  true_values <- data.frame(
    parameter = factor(
      c("Baseline", "Trend", "Level Change", "Slope Change"),
      levels = c("Baseline", "Trend", "Level Change", "Slope Change")
    ),
    true_value = c(
      true_params$baseline, true_params$trend,
      true_params$level_change, true_params$slope_change
    ) * scale_factor
  )

  ggplot2::ggplot(
    plot_data,
    ggplot2::aes(x = t_total, y = mean, color = method, fill = method)
  ) +
    ggplot2::geom_ribbon(
      ggplot2::aes(ymin = q05, ymax = q95),
      alpha = 0.2, color = NA
    ) +
    ggplot2::geom_line(linewidth = 1) +
    ggplot2::geom_point(size = 1.5) +
    ggplot2::geom_hline(
      data = true_values,
      ggplot2::aes(yintercept = true_value),
      linetype = "dashed", color = "black", linewidth = 0.8
    ) +
    ggplot2::facet_wrap(~parameter, scales = "free_y", ncol = 2) +
    ggplot2::scale_x_log10() +
    ggplot2::scale_color_manual(
      values = c(
        "OLS" = "#D55E00", "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9", "IV" = "#009E73"
      )
    ) +
    ggplot2::scale_fill_manual(
      values = c(
        "OLS" = "#D55E00", "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9", "IV" = "#009E73"
      )
    ) +
    ggplot2::labs(
      title = sprintf(
        "ITS graph comparison (y_rho = %.1f, AR(1) error phi = %.1f)",
        y_rho_value, true_params$ar_coef
      ),
      subtitle = "Line: mean, band: 5-95 percentile, dashed: true value",
      x = "Total observations (log scale)",
      y = "Estimate",
      color = "Method",
      fill = "Method"
    ) +
    ggplot2::theme_minimal(base_family = "noto") +
    ggplot2::theme(legend.position = "top")
}

#' 水準変化のみ、ブログ型DGPとTurner型DGPの並置グラフ
#'
#' @param summary_df summarize_its_graph_grid() の出力（y_rho = 0 と 0.5 の両方）
#' @return ggplot2オブジェクト
#'
plot_its_level_comparison <- function(summary_df) {
  plot_data <- summary_df |>
    dplyr::filter(parameter == "level_change") |>
    dplyr::mutate(
      dgp = factor(
        ifelse(y_rho == 0, "Turner DGP: y_rho=0", "Blog DGP: y_rho=0.5"),
        levels = c("Blog DGP: y_rho=0.5", "Turner DGP: y_rho=0")
      ),
      method = factor(
        method,
        levels = c("OLS", "OLS (Lag)", "IV", "ARIMA")
      )
    )

  ggplot2::ggplot(
    plot_data,
    ggplot2::aes(x = t_total, y = mean, color = method, fill = method)
  ) +
    ggplot2::geom_ribbon(
      ggplot2::aes(ymin = q05, ymax = q95),
      alpha = 0.2, color = NA
    ) +
    ggplot2::geom_line(linewidth = 1) +
    ggplot2::geom_point(size = 1.5) +
    ggplot2::geom_hline(
      yintercept = -10, linetype = "dashed", color = "black", linewidth = 0.8
    ) +
    ggplot2::geom_hline(
      yintercept = -5, linetype = "dotted", color = "gray40", linewidth = 0.8
    ) +
    ggplot2::facet_wrap(~dgp, ncol = 2) +
    ggplot2::scale_x_log10() +
    ggplot2::scale_color_manual(
      values = c(
        "OLS" = "#D55E00", "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9", "IV" = "#009E73"
      )
    ) +
    ggplot2::scale_fill_manual(
      values = c(
        "OLS" = "#D55E00", "OLS (Lag)" = "#E69F00",
        "ARIMA" = "#56B4E9", "IV" = "#009E73"
      )
    ) +
    ggplot2::labs(
      title = "Level change: same estimators, DGP differs in outcome feedback",
      subtitle = "Dashed: mean-model level -10, dotted: scaled (1-rho)*(-10) = -5",
      x = "Total observations (log scale)",
      y = "Level-change estimate",
      color = "Method",
      fill = "Method"
    ) +
    ggplot2::theme_minimal(base_family = "noto") +
    ggplot2::theme(legend.position = "top")
}

#' Prais-Winsten変換後の二乗和などを rho の二次式で表すための前計算
#'
#' 変換後の X'X, X'y, y'y はいずれも rho の二次式になる。
#' これを使うと、ML/REMLのプロファイル目的関数を高速に評価できる。
#'
#' @param X 計画行列
#' @param y 結果変数ベクトル
#' @return 二次式の係数を含むリスト
#'
pw_quadratic_terms <- function(X, y) {
  n <- nrow(X)
  list(
    n = n,
    p = ncol(X),
    # X'X(rho) = A - rho * B + rho^2 * C
    A = crossprod(X),
    B = crossprod(X[-1, , drop = FALSE], X[-n, , drop = FALSE]) +
      crossprod(X[-n, , drop = FALSE], X[-1, , drop = FALSE]),
    C = crossprod(X) - tcrossprod(X[n, ]) - tcrossprod(X[1, ]),
    # X'y(rho) = d0 - rho * d1 + rho^2 * d2
    d0 = as.numeric(crossprod(X, y)),
    d1 = as.numeric(
      crossprod(X[-1, , drop = FALSE], y[-n]) +
        crossprod(X[-n, , drop = FALSE], y[-1])
    ),
    d2 = as.numeric(-X[1, ] * y[1] + crossprod(X[-n, , drop = FALSE], y[-n])),
    # y'y(rho) = e0 + rho * e1 + rho^2 * e2
    e0 = sum(y^2),
    e1 = -2 * sum(y[-1] * y[-n]),
    e2 = -y[1]^2 + sum(y[-n]^2)
  )
}

#' 与えた rho に対するGLS推定量と変換後残差二乗和
#'
#' @param terms pw_quadratic_terms() の出力
#' @param rho AR(1)係数
#' @return list(beta, ssr, xtx_inv)
#'
pw_gls_at_rho <- function(terms, rho) {
  xtx <- terms$A - rho * terms$B + rho^2 * terms$C
  xty <- terms$d0 - rho * terms$d1 + rho^2 * terms$d2
  yty <- terms$e0 + rho * terms$e1 + rho^2 * terms$e2
  xtx_inv <- solve(xtx)
  beta <- as.numeric(xtx_inv %*% xty)
  ssr <- yty - sum(beta * xty)
  list(beta = beta, ssr = ssr, xtx_inv = xtx_inv)
}

#' 被覆率比較用の5方法で水準変化・傾き変化と標準誤差を推定する
#'
#' 方法: OLS素朴 / OLS Newey-West(lag 1) / Prais-Winsten（反復）/
#' AR(1)誤差ML / AR(1)誤差REML。ML/REMLの標準誤差は rho を固定した
#' plug-in であり、rho の推定不確実性は含まない。
#'
#' @param data simulate_its_data() の出力
#' @return data.frame（method, level_change, level_se, slope_change, slope_se, rho_hat）
#'
estimate_its_coverage_methods <- function(data) {
  X <- cbind(
    intercept = 1,
    time = data$time,
    intervention = data$intervention,
    time_after = data$time_after
  )
  y <- data$y
  n <- length(y)
  p <- ncol(X)
  xtx_inv <- solve(crossprod(X))
  beta_ols <- as.numeric(xtx_inv %*% crossprod(X, y))
  resid <- as.numeric(y - X %*% beta_ols)
  s2 <- sum(resid^2) / (n - p)

  # Newey-West (lag 1, Bartlett重み 0.5, 自由度調整なし)
  meat <- crossprod(X * resid)
  cross_term <- crossprod(
    X[-1, , drop = FALSE],
    X[-n, , drop = FALSE] * (resid[-1] * resid[-n])
  )
  meat <- meat + 0.5 * (cross_term + t(cross_term))
  var_nw <- xtx_inv %*% meat %*% xtx_inv

  terms <- pw_quadratic_terms(X, y)

  # Prais-Winsten: 残差のlag-1回帰で rho を更新しながら反復
  rho_pw <- sum(resid[-1] * resid[-n]) / sum(resid[-n]^2)
  fit_pw <- NULL
  for (iter in seq_len(20)) {
    rho_pw <- max(-0.95, min(0.95, rho_pw))
    fit_pw <- pw_gls_at_rho(terms, rho_pw)
    resid_pw <- as.numeric(y - X %*% fit_pw$beta)
    rho_new <- sum(resid_pw[-1] * resid_pw[-n]) / sum(resid_pw[-n]^2)
    if (abs(rho_new - rho_pw) < 1e-4) {
      rho_pw <- rho_new
      break
    }
    rho_pw <- rho_new
  }
  rho_pw <- max(-0.95, min(0.95, rho_pw))
  fit_pw <- pw_gls_at_rho(terms, rho_pw)

  # AR(1)誤差ML / REML: rho のプロファイル目的関数を最小化
  # ML:   n * log(SSR) - log(1 - rho^2)
  # REML: (n - p) * log(SSR) - log(1 - rho^2) + log|X'V^{-1}X|
  objective <- function(rho, reml) {
    fit <- pw_gls_at_rho(terms, rho)
    if (!is.finite(fit$ssr) || fit$ssr <= 0) {
      return(1e12)
    }
    xtx <- terms$A - rho * terms$B + rho^2 * terms$C
    logdet_xtx <- as.numeric(determinant(xtx, logarithm = TRUE)$modulus)
    if (reml) {
      (n - p) * log(fit$ssr) - log(1 - rho^2) + logdet_xtx
    } else {
      n * log(fit$ssr) - log(1 - rho^2)
    }
  }
  rho_ml <- optimize(objective, interval = c(-0.95, 0.95), reml = FALSE)$minimum
  rho_reml <- optimize(objective, interval = c(-0.95, 0.95), reml = TRUE)$minimum
  fit_ml <- pw_gls_at_rho(terms, rho_ml)
  fit_reml <- pw_gls_at_rho(terms, rho_reml)

  make_row <- function(method, beta, var_beta, rho_hat) {
    data.frame(
      method = method,
      level_change = beta[3],
      level_se = sqrt(var_beta[3, 3]),
      slope_change = beta[4],
      slope_se = sqrt(var_beta[4, 4]),
      rho_hat = rho_hat,
      stringsAsFactors = FALSE
    )
  }

  rbind(
    make_row("OLS naive", beta_ols, s2 * xtx_inv, NA_real_),
    make_row("OLS Newey-West(1)", beta_ols, var_nw, NA_real_),
    make_row(
      "Prais-Winsten", fit_pw$beta,
      (fit_pw$ssr / (n - p)) * fit_pw$xtx_inv, rho_pw
    ),
    make_row(
      "AR(1) ML (plug-in SE)", fit_ml$beta,
      (fit_ml$ssr / n) * fit_ml$xtx_inv, rho_ml
    ),
    make_row(
      "AR(1) REML (plug-in SE)", fit_reml$beta,
      (fit_reml$ssr / (n - p)) * fit_reml$xtx_inv, rho_reml
    )
  )
}

#' 被覆率用モンテカルロ（Turner型DGP、介入前後同数）
#'
#' @param n_grid 総観測数の格子（偶数）
#' @param n_sim 反復数
#' @param true_params baseline, trend, level_change, slope_change,
#'   ar_coef, noise_sd を含むリスト
#' @param seed 乱数シードの起点
#' @return data.frame（N, sim_id, method, 各推定値と標準誤差, rho_hat）
#'
run_its_coverage <- function(n_grid = c(24, 48, 100),
                             n_sim = 4000,
                             true_params,
                             seed = 20261231) {
  purrr::map_dfr(n_grid, function(N) {
    purrr::map_dfr(seq_len(n_sim), function(sim_id) {
      data <- simulate_its_data(
        t_before = N / 2,
        t_after = N / 2,
        baseline = true_params$baseline,
        trend = true_params$trend,
        level_change = true_params$level_change,
        slope_change = true_params$slope_change,
        noise_sd = true_params$noise_sd,
        y_rho = 0,
        ar_coef = true_params$ar_coef,
        seed = seed + N * 100000 + sim_id
      )
      est <- estimate_its_coverage_methods(data)
      data.frame(
        N = N,
        sim_id = sim_id,
        est,
        stringsAsFactors = FALSE
      )
    })
  })
}

#' 被覆率結果の集約
#'
#' @param results run_its_coverage() の出力
#' @param true_params 真のパラメータのリスト
#' @return data.frame（N, method, parameter, bias, emp_sd, mean_se,
#'   coverage95, mean_rho_hat）
#'
summarize_its_coverage <- function(results, true_params) {
  long <- rbind(
    data.frame(
      N = results$N,
      method = results$method,
      parameter = "Level Change",
      estimate = results$level_change,
      se = results$level_se,
      true_value = true_params$level_change,
      rho_hat = results$rho_hat,
      stringsAsFactors = FALSE
    ),
    data.frame(
      N = results$N,
      method = results$method,
      parameter = "Slope Change",
      estimate = results$slope_change,
      se = results$slope_se,
      true_value = true_params$slope_change,
      rho_hat = results$rho_hat,
      stringsAsFactors = FALSE
    )
  )

  long |>
    dplyr::group_by(N, method, parameter) |>
    dplyr::summarise(
      reps = dplyr::n(),
      bias = mean(estimate - true_value),
      emp_sd = sd(estimate),
      mean_se = mean(se),
      coverage95 = mean(
        abs(estimate - true_value) <= qt(0.975, df = N[1] - 4) * se
      ),
      mean_rho_hat = ifelse(all(is.na(rho_hat)), NA_real_, mean(rho_hat, na.rm = TRUE)),
      .groups = "drop"
    )
}
