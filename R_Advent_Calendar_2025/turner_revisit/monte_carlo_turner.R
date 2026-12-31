# Turner et al. (2021) 再訪: ブログのグラフ比較をTurner型DGPで再現し、
# あわせて被覆率を確認する。Python版 sim_turner_dgp.py に対応する。
#
# 実行方法（R_Advent_Calendar_2025 を作業ディレクトリにして）:
#   Rscript turner_revisit/monte_carlo_turner.R
# 必要なパッケージ: tidyverse, forecast, ivreg
# 出力は turner_revisit/output/ に保存される（.gitignore により未コミット）。
#
# 反復数の既定値はPython版に合わせているが、Rでは ivreg と forecast::Arima の
# 反復実行に時間がかかる。試運転では n_sim と n_sim_coverage を小さくすること。

library(tidyverse)
library(forecast)
library(ivreg)

# スクリプトの場所から module.R を読み込む
args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
if (length(file_arg) > 0) {
  script_dir <- dirname(sub("^--file=", "", file_arg[1]))
} else {
  script_dir <- file.path(getwd(), "turner_revisit")
}
source(file.path(script_dir, "..", "module", "module.R"))

output_dir <- file.path(script_dir, "output")
dir.create(output_dir, showWarnings = FALSE, recursive = TRUE)

# 真のパラメータ（ブログの設定。ar_coef は誤差項のAR(1)係数）
true_params <- list(
  baseline = 50,
  trend = 0.5,
  level_change = -10,
  slope_change = 1.0,
  ar_coef = 0.5,
  noise_sd = 0.3
)

# シミュレーション設定
t_before_grid <- c(50, 100, 200, 400, 800, 1600)
n_sim <- 2000
n_sim_arima <- 400
n_sim_coverage <- 4000

# 1. グラフ比較: Turner型（y_rho = 0）とブログ型（y_rho = 0.5）
cat("グラフ比較（Turner型DGP）...\n")
results_turner <- run_its_graph_grid(
  t_before_grid = t_before_grid,
  n_sim = n_sim,
  n_sim_arima = n_sim_arima,
  true_params = true_params,
  y_rho = 0
)

cat("グラフ比較（ブログ型DGP）...\n")
results_blog <- run_its_graph_grid(
  t_before_grid = t_before_grid,
  n_sim = n_sim,
  n_sim_arima = n_sim_arima,
  true_params = true_params,
  y_rho = 0.5
)

graph_summary <- summarize_its_graph_grid(
  bind_rows(results_turner, results_blog)
)
write_csv(
  graph_summary,
  file.path(output_dir, "graph_grid_summary.csv")
)

p_turner <- plot_its_graph_grid(graph_summary, true_params, y_rho_value = 0)
ggsave(
  file.path(output_dir, "fig_blog_graph_turner_dgp.png"),
  plot = p_turner, width = 11, height = 7, dpi = 160
)

p_level <- plot_its_level_comparison(graph_summary)
ggsave(
  file.path(output_dir, "fig_level_blog_vs_turner.png"),
  plot = p_level, width = 11, height = 4.2, dpi = 160
)

print(
  graph_summary |>
    filter(parameter == "level_change") |>
    select(y_rho, t_total, method, n, mean, sd, q05, q95)
)

# 2. 被覆率: Turner型DGP、介入前後同数
cat("被覆率...\n")
coverage_results <- run_its_coverage(
  n_grid = c(24, 48, 100),
  n_sim = n_sim_coverage,
  true_params = true_params
)
coverage_summary <- summarize_its_coverage(coverage_results, true_params)
write_csv(
  coverage_summary,
  file.path(output_dir, "coverage_summary.csv")
)
print(coverage_summary)
