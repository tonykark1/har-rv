# Bitcoin Realized Volatility Forecasting with HAR-RV

## Question

Can heterogeneous volatility persistence improve short-horizon forecasts of
Bitcoin realized volatility?

This project implements a Heterogeneous Autoregressive Realized Volatility
(HAR-RV) model using Bitcoin 1-minute returns and evaluates it in a strictly
out-of-sample forecasting exercise.

## Data

The dataset contains 1-minute log returns on the Binance USD-M BTCUSDT
perpetual future. The sample runs over UTC calendar days from 1 July to
23 October 2025.

Daily realized variance is constructed from intraday log returns as

$$
RV_t = \sum_{i=1}^{M_t} r_{t,i}^2.
$$

Days with fewer than 1,400 one-minute returns would be dropped; none are in this
window, so the sample contains 115 consecutive daily observations.

The HAR feature construction leaves 93 usable observations, of which the final
33 are evaluated out of sample.

## Model

The model is estimated in log realized variance:

$$
\log RV_{t+1}
=
\beta_0
+
\beta_d \log RV_t
+
\beta_w \log RV_t^{(w)}
+
\beta_m \log RV_t^{(m)}
+
\epsilon_{t+1}.
$$

where

$$
RV_t^{(w)}
=
\frac{1}{5}
\sum_{j=0}^{4} RV_{t-j}
$$

and

$$
RV_t^{(m)}
=
\frac{1}{22}
\sum_{j=0}^{21} RV_{t-j}.
$$

The daily, weekly and monthly components provide a parsimonious approximation
to persistent volatility dynamics across heterogeneous market horizons.

Because the regression is estimated in logs, forecasts are transformed back to
variance levels using Duan's smearing correction.

## Validation

Forecasts use an expanding estimation window.

All predictors are constructed exclusively from information available at or
before the forecast origin. Forecast performance is evaluated only on
observations excluded from model estimation.

HAR-RV is compared against the persistence benchmark

$$
\widehat{RV}_{t+1}=RV_t.
$$

No random train/test split is used.

## Results

| Model | RMSE | MAE | QLIKE |
|---|---:|---:|---:|
| Persistence | 0.001496 | 0.000538 | 0.9560 |
| HAR-RV | 0.001113 | 0.000344 | 0.7963 |

HAR-RV reduced RMSE by approximately 25.6%, MAE by 36.1%, and QLIKE by
16.7% relative to persistence.

Its out-of-sample R² relative to persistence was approximately 0.45.

These differences are not statistically significant. Diebold-Mariano tests of
equal one-step-ahead loss give p-values of 0.33 (squared error), 0.25
(absolute error) and 0.49 (QLIKE), which is unsurprising with 33 forecasts.

A large part of the RMSE gain comes from a single day. On 11 October the
persistence forecast carries forward the 10 October shock, while HAR-RV
spreads it across the weekly and monthly components. Excluding 10 and 11
October (31 forecasts), HAR-RV still has lower losses than persistence (RMSE
0.000221 against 0.000253, MAE 0.000154 against 0.000186, QLIKE 0.212 against
0.484), but the RMSE margin narrows to about 13%.

The data file also contains 24 October 2025. Including it gives 34 forecasts
and the same ranking, with an out-of-sample R² of 0.446.

## Forecast performance

![Out-of-sample forecasts](output/forecast_vs_actual.png)

HAR-RV captures the broad persistence of Bitcoin realized volatility and
outperforms the naïve persistence benchmark over the test period.

However, forecast performance deteriorates sharply around abrupt volatility
shocks.

## Extreme-volatility failure

![Realized volatility](output/rv_timeseries.png)

The largest event in the out-of-sample period occurred on 10 October 2025.

Realized variance increased far beyond the level implied by recent daily,
weekly and monthly volatility.

Realized variance on that day was 0.00654. The HAR-RV forecast was 0.00027 and
the persistence forecast 0.00034, so neither model anticipated the event.

This illustrates an important limitation of the model: HAR captures persistent
volatility dynamics well but cannot anticipate genuinely new jumps or abrupt
regime changes using lagged realized volatility alone.

## Forecast vs realized volatility

![Forecast scatter](output/forecast_scatter.png)

The dashed 45-degree line represents a perfect forecast.

The extreme October observation makes the model's principal failure mode
visually clear.

## Evaluation metrics

Forecasts are evaluated using RMSE, MAE and QLIKE.

$$
QLIKE_t
=
\frac{RV_t}{\widehat{RV}_t}
-
\log\left(
\frac{RV_t}{\widehat{RV}_t}
\right)
-
1.
$$

QLIKE is particularly useful for volatility forecasting because realized
variance is itself a noisy proxy for latent integrated variance.

## Limitations

- The out-of-sample period contains only 33 observations, and the forecast
  gains over persistence are not statistically significant.
- The analysis covers one Bitcoin market regime and should not be generalized
  automatically to other assets or periods.
- The baseline HAR specification contains no explicit jump, regime-switching,
  options-implied, or cross-asset information.

## Reproducing the results

Requirements: R (tested with 4.6.1) and the `data.table` package. Place the
1-minute return file described in [data/README.md](data/README.md) in `data/`
and run, from the repository root,

```
Rscript R/har_rv_analysis.R
```

The script writes the figures to `output/` and the metric tables
(`forecast_results.csv`, `dm_tests.csv`, `forecast_results_ex_shock.csv`,
`oos_forecasts.csv`) to `results/`. The committed copies of these files were
produced by this script. The raw data are not included in the repository.

## Possible extensions

Natural extensions include HAR-J, realized semivariance, longer samples,
regularized cross-asset predictors, regime-dependent models and probabilistic
volatility forecasts.

The purpose of this repository is deliberately narrower: demonstrate a clean,
leakage-safe implementation and evaluation of the standard HAR-RV forecasting
framework.
