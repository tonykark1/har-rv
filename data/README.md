# Data

The analysis expects either:

`btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC.rds`

or

`btc_eth_perp_1m_returns_2025_07_01_2025_10_24_UTC.csv`

in this directory.

Required columns:

- `open_time`
- `ret_btc`

The source dataset contains Binance USD-M BTCUSDT perpetual-futures 1-minute
prices/returns.

Daily realized variance is reconstructed directly by the analysis script rather
than storing precomputed daily features.

The file covers 1 July to 24 October 2025 (UTC). The script restricts the
sample to 1 July to 23 October 2025 through `SAMPLE_START` and `SAMPLE_END`,
which is the window used for the reported results.
