# =============================================================================
# BTC REALIZED VOLATILITY FORECASTING WITH HAR-RV
#
# Data:
#   BTC 1-minute perpetual futures returns
#   July-October 2025
#
# Objective:
#   Forecast next-day realized variance using HAR-RV and compare
#   against a persistence benchmark in a strict out-of-sample test.
#
# Outputs:
#   output/rv_timeseries.png
#   output/forecast_vs_actual.png
#   output/forecast_scatter.png
#   results/forecast_results.csv
# =============================================================================


# =============================================================================
# 0. PACKAGES
# =============================================================================

if (!requireNamespace("data.table", quietly = TRUE)) {
  install.packages("data.table")
}

library(data.table)


# =============================================================================
# 1. SETTINGS
# =============================================================================

INITIAL_TRAIN <- 60L
MIN_DAILY_OBS <- 1400L
EPS <- 1e-12

# Sample window (UTC calendar days). The data file also contains
# 24 October 2025; the reported results use days up to 23 October.
SAMPLE_START <- as.Date("2025-07-01")
SAMPLE_END <- as.Date("2025-10-23")

DATA_RDS <- file.path(
  "data",
  "btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC.rds"
)

DATA_CSV <- file.path(
  "data",
  "btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC.csv"
)


dir.create(
  "output",
  showWarnings = FALSE,
  recursive = TRUE
)

dir.create(
  "results",
  showWarnings = FALSE,
  recursive = TRUE
)


# =============================================================================
# 2. LOAD DATA
# =============================================================================

if (file.exists(DATA_RDS)) {

  dt <- as.data.table(
    readRDS(DATA_RDS)
  )

} else if (file.exists(DATA_CSV)) {

  dt <- fread(DATA_CSV)

} else if (
  exists(
    "btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC"
  )
) {

  dt <- as.data.table(
    copy(
      btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC
    )
  )

} else {

  stop(
    paste0(
      "\nData not found.\n\n",
      "Place either the .rds or .csv file inside data/.\n"
    )
  )
}


required_columns <- c(
  "open_time",
  "ret_btc"
)

missing_columns <- setdiff(
  required_columns,
  names(dt)
)

if (length(missing_columns) > 0) {

  stop(
    paste(
      "Missing required columns:",
      paste(
        missing_columns,
        collapse = ", "
      )
    )
  )
}


dt[
  ,
  open_time :=
    as.POSIXct(
      open_time,
      tz = "UTC"
    )
]

setorder(
  dt,
  open_time
)

dt <- dt[
  !is.na(open_time) &
    is.finite(ret_btc)
]

dt[
  ,
  date :=
    as.Date(
      open_time,
      tz = "UTC"
    )
]


# =============================================================================
# 3. DAILY REALIZED VARIANCE
#
# RV_t = sum_i r_{t,i}^2
# =============================================================================

daily <- dt[
  ,
  .(
    RV =
      sum(
        ret_btc^2
      ),

    n_obs =
      .N
  ),
  by = date
]

setorder(
  daily,
  date
)

daily <- daily[
  n_obs >= MIN_DAILY_OBS &
    date >= SAMPLE_START &
    date <= SAMPLE_END
]


if (nrow(daily) != 115L) {

  warning(
    paste(
      "Expected 115 complete days but found",
      nrow(daily)
    )
  )
}

# HAR lags and the lead target are taken by row, so a dropped day would
# silently turn a one-day-ahead target into a multi-day one. Refuse gaps.
if (any(diff(daily$date) != 1)) {
  stop("Daily sample has calendar gaps; HAR row lags would be misaligned.")
}


# =============================================================================
# 4. HAR COMPONENTS
#
# Daily:
#   RV_t
#
# Weekly:
#   mean(RV_t, ..., RV_{t-4})
#
# Monthly:
#   mean(RV_t, ..., RV_{t-21})
# =============================================================================

daily[
  ,
  RV_d :=
    RV
]

daily[
  ,
  RV_w :=
    frollmean(
      RV,
      n = 5,
      align = "right"
    )
]

daily[
  ,
  RV_m :=
    frollmean(
      RV,
      n = 22,
      align = "right"
    )
]


# =============================================================================
# 5. LOG HAR SPECIFICATION
#
# log(RV_{t+1}) =
#
#   beta_0
# + beta_d log(RV_t)
# + beta_w log(RV_t^weekly)
# + beta_m log(RV_t^monthly)
# + error
# =============================================================================

daily[
  ,
  log_RV_d :=
    log(
      RV_d + EPS
    )
]

daily[
  ,
  log_RV_w :=
    log(
      RV_w + EPS
    )
]

daily[
  ,
  log_RV_m :=
    log(
      RV_m + EPS
    )
]


# =============================================================================
# 6. NEXT-DAY TARGET
# =============================================================================

daily[
  ,
  RV_next :=
    shift(
      RV,
      type = "lead"
    )
]

daily[
  ,
  log_RV_next :=
    log(
      RV_next + EPS
    )
]

daily[
  ,
  target_date :=
    shift(
      date,
      type = "lead"
    )
]


har_data <- daily[
  complete.cases(
    RV,
    RV_d,
    RV_w,
    RV_m,
    log_RV_d,
    log_RV_w,
    log_RV_m,
    RV_next,
    log_RV_next,
    target_date
  )
]

setorder(
  har_data,
  date
)


cat("\n")
cat("============================================\n")
cat(" FORECAST SAMPLE\n")
cat("============================================\n")

cat(
  "Daily observations:",
  nrow(daily),
  "\n"
)

cat(
  "HAR observations:",
  nrow(har_data),
  "\n"
)

cat(
  "Initial training observations:",
  INITIAL_TRAIN,
  "\n"
)

cat(
  "OOS forecasts:",
  nrow(har_data) - INITIAL_TRAIN,
  "\n"
)


if (nrow(har_data) <= INITIAL_TRAIN) {
  stop("Not enough observations for the OOS experiment.")
}


# =============================================================================
# 7. DUAN SMEARING
#
# The regression is fitted in logs.
# Smearing corrects retransformation back to RV levels.
# =============================================================================

smear_forecast <- function(
  model,
  test
) {

  pred_log <- as.numeric(
    predict(
      model,
      newdata = test
    )
  )

  smear <- mean(
    exp(
      residuals(model)
    ),
    na.rm = TRUE
  )

  exp(pred_log) * smear
}


# =============================================================================
# 8. EXPANDING-WINDOW OUT-OF-SAMPLE FORECAST
# =============================================================================

oos <- data.table(

  origin_date =
    as.Date(character()),

  target_date =
    as.Date(character()),

  RV_actual =
    numeric(),

  Persistence =
    numeric(),

  HAR_RV =
    numeric()
)


for (
  i in (INITIAL_TRAIN + 1):nrow(har_data)
) {

  train <- har_data[
    1:(i - 1)
  ]

  test <- har_data[
    i
  ]


  # ---------------------------------------------------------------------------
  # Naive persistence:
  #
  # E_t[RV_{t+1}] = RV_t
  # ---------------------------------------------------------------------------

  pred_persistence <- test$RV


  # ---------------------------------------------------------------------------
  # HAR-RV
  # ---------------------------------------------------------------------------

  model <- lm(

    log_RV_next ~

      log_RV_d +
      log_RV_w +
      log_RV_m,

    data = train
  )


  pred_har <- smear_forecast(
    model,
    test
  )


  oos <- rbind(

    oos,

    data.table(

      origin_date =
        test$date,

      target_date =
        test$target_date,

      RV_actual =
        test$RV_next,

      Persistence =
        pred_persistence,

      HAR_RV =
        pred_har
    )
  )
}


# =============================================================================
# 9. FORECAST METRICS
# =============================================================================

qlike <- function(
  actual,
  forecast
) {

  actual / forecast -
    log(
      actual / forecast
    ) -
    1
}


forecast_metrics <- function(
  actual,
  forecast
) {

  data.table(

    RMSE =
      sqrt(
        mean(
          (actual - forecast)^2
        )
      ),

    MAE =
      mean(
        abs(
          actual - forecast
        )
      ),

    QLIKE =
      mean(
        qlike(
          actual,
          forecast
        )
      )
  )
}


results <- rbind(

  cbind(
    Model = "Persistence",
    forecast_metrics(
      oos$RV_actual,
      oos$Persistence
    )
  ),

  cbind(
    Model = "HAR-RV",
    forecast_metrics(
      oos$RV_actual,
      oos$HAR_RV
    )
  ),

  fill = TRUE
)


results[
  ,
  Model :=
    as.character(Model)
]


# =============================================================================
# 10. OOS R-SQUARED VS PERSISTENCE
# =============================================================================

oos_r2 <- 1 -

  sum(
    (
      oos$RV_actual -
        oos$HAR_RV
    )^2
  ) /

  sum(
    (
      oos$RV_actual -
        oos$Persistence
    )^2
  )


results[
  Model == "HAR-RV",
  OOS_R2_vs_Persistence :=
    oos_r2
]

results[
  Model == "Persistence",
  OOS_R2_vs_Persistence :=
    0
]


# =============================================================================
# 10b. DIEBOLD-MARIANO TESTS AND SHOCK SENSITIVITY
#
# One-step-ahead forecasts, so the loss differential is tested with its
# ordinary standard error (h = 1). Positive mean: HAR-RV has lower loss.
# The sensitivity table drops 10 October (the shock) and 11 October (the
# day persistence carries the shock forward).
# =============================================================================

dm_test <- function(loss_bench, loss_model) {

  d <- loss_bench - loss_model
  stat <- mean(d) / sqrt(var(d) / length(d))

  data.table(
    mean_loss_diff = mean(d),
    DM_stat = stat,
    p_value = 2 * pt(-abs(stat), df = length(d) - 1)
  )
}

dm_results <- rbind(
  cbind(
    Loss = "Squared error",
    dm_test(
      (oos$RV_actual - oos$Persistence)^2,
      (oos$RV_actual - oos$HAR_RV)^2
    )
  ),
  cbind(
    Loss = "Absolute error",
    dm_test(
      abs(oos$RV_actual - oos$Persistence),
      abs(oos$RV_actual - oos$HAR_RV)
    )
  ),
  cbind(
    Loss = "QLIKE",
    dm_test(
      qlike(oos$RV_actual, oos$Persistence),
      qlike(oos$RV_actual, oos$HAR_RV)
    )
  )
)

oos_ex_shock <- oos[
  !target_date %in% as.Date(c("2025-10-10", "2025-10-11"))
]

results_ex_shock <- rbind(
  cbind(
    Model = "Persistence",
    forecast_metrics(oos_ex_shock$RV_actual, oos_ex_shock$Persistence)
  ),
  cbind(
    Model = "HAR-RV",
    forecast_metrics(oos_ex_shock$RV_actual, oos_ex_shock$HAR_RV)
  )
)

fwrite(dm_results, file.path("results", "dm_tests.csv"))
fwrite(results_ex_shock, file.path("results", "forecast_results_ex_shock.csv"))

cat("\nDiebold-Mariano tests (persistence minus HAR-RV loss):\n")
print(dm_results)
cat("\nMetrics excluding 10-11 October 2025 (n =", nrow(oos_ex_shock), "):\n")
print(results_ex_shock)


# =============================================================================
# 11. SAVE RESULTS
# =============================================================================

fwrite(
  results,
  file.path(
    "results",
    "forecast_results.csv"
  )
)


fwrite(
  oos,
  file.path(
    "results",
    "oos_forecasts.csv"
  )
)


cat("\n")
cat("============================================\n")
cat(" OUT-OF-SAMPLE RESULTS\n")
cat("============================================\n")

print(results)


# =============================================================================
# 12. FIGURE 1
#
# DAILY REALIZED VARIANCE THROUGH TIME
# =============================================================================

shock_date <- as.Date(
  "2025-10-10"
)


shock_row <- daily[
  date == shock_date
]


png(
  file.path(
    "output",
    "rv_timeseries.png"
  ),
  width = 1400,
  height = 800,
  res = 140
)


plot(

  daily$date,
  daily$RV,

  type = "l",

  lwd = 2,

  xlab =
    "Date",

  ylab =
    "Daily Realized Variance",

  main =
    "Bitcoin Daily Realized Variance"
)


if (nrow(shock_row) == 1) {

  points(

    shock_row$date,
    shock_row$RV,

    pch = 19,
    cex = 1.3
  )


  text(

    shock_row$date,
    shock_row$RV,

    labels =
      "10 Oct 2025",

    pos = 2,
    cex = 0.9
  )
}


dev.off()


# =============================================================================
# 13. FIGURE 2
#
# OOS ACTUAL VS FORECAST THROUGH TIME
# =============================================================================

png(
  file.path(
    "output",
    "forecast_vs_actual.png"
  ),
  width = 1400,
  height = 800,
  res = 140
)


plot(

  oos$target_date,
  oos$RV_actual,

  type = "l",

  lwd = 2,

  xlab =
    "Target Date",

  ylab =
    "Realized Variance",

  main =
    "Out-of-Sample Bitcoin Volatility Forecasts"
)


lines(

  oos$target_date,
  oos$HAR_RV,

  lty = 2,
  lwd = 2
)


lines(

  oos$target_date,
  oos$Persistence,

  lty = 3,
  lwd = 1.5
)


legend(

  "topleft",

  legend = c(
    "Realized RV",
    "HAR-RV forecast",
    "Persistence"
  ),

  lty = c(
    1,
    2,
    3
  ),

  lwd = c(
    2,
    2,
    1.5
  ),

  bty = "n"
)


dev.off()


# =============================================================================
# 14. FIGURE 3
#
# FORECAST VS REALIZED RV
# =============================================================================

plot_max <- max(
  c(
    oos$RV_actual,
    oos$HAR_RV
  ),
  na.rm = TRUE
)


png(
  file.path(
    "output",
    "forecast_scatter.png"
  ),
  width = 900,
  height = 900,
  res = 140
)


plot(

  oos$HAR_RV,
  oos$RV_actual,

  pch = 19,

  xlim = c(
    0,
    plot_max
  ),

  ylim = c(
    0,
    plot_max
  ),

  xlab =
    "HAR-RV Forecast",

  ylab =
    "Realized RV",

  main =
    "HAR-RV Forecast vs Realized Volatility"
)


abline(
  a = 0,
  b = 1,
  lty = 2,
  lwd = 2
)


shock_oos <- oos[
  target_date == shock_date
]


if (nrow(shock_oos) == 1) {

  points(

    shock_oos$HAR_RV,
    shock_oos$RV_actual,

    pch = 19,
    cex = 1.5
  )


  text(

    shock_oos$HAR_RV,
    shock_oos$RV_actual,

    labels =
      "10 Oct",

    pos = 4,
    cex = 0.9
  )
}


dev.off()


# =============================================================================
# 15. FINAL CONSOLE SUMMARY
# =============================================================================

cat("\n")
cat("============================================\n")
cat(" PROJECT COMPLETE\n")
cat("============================================\n")

cat(
  "Figures written to output/\n"
)

cat(
  "Metrics written to results/forecast_results.csv\n"
)

cat(
  "OOS R2 vs persistence:",
  round(
    oos_r2,
    4
  ),
  "\n"
)


shock <- oos[
  target_date ==
    shock_date
]


if (nrow(shock) == 1) {

  cat("\n10 October 2025 shock:\n")

  cat(
    "Actual RV:",
    shock$RV_actual,
    "\n"
  )

  cat(
    "HAR-RV:",
    shock$HAR_RV,
    "\n"
  )

  cat(
    "Persistence:",
    shock$Persistence,
    "\n"
  )
}
