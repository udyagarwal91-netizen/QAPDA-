# 0037 — Replace credit counts each brand's part of a Replace order (27 Nov 2026)

Money review "Review of 0049", finding L4 (a bug since 0021, no new business rule). Migration 0053.
When one brand cancels its part of a multi-brand Replace order, that part's MRP goes back to the shop's Replace credit
(before, the credit came back only if the whole order was cancelled). The reserved-fee cap from 0051 uses the same sum.
