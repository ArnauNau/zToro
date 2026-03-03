const std = @import("std");

const empty_positions: []const std.json.Value = &.{};

pub const PortfolioStats = struct {
    positions: usize = 0,
    cash: ?f64 = null,
    invested: f64 = 0,
    market_value: f64 = 0,
    pnl: f64 = 0,
    pnl_pct: ?f64 = null,
    winners: usize = 0,
    losers: usize = 0,
    flat: usize = 0,
    largest_label: []const u8 = "",
    largest_instrument_id: ?i64 = null,
    largest_market_value: f64 = 0,
    largest_weight_pct: ?f64 = null,
};

pub const InstrumentDetails = struct {
    display_name: ?[]u8 = null,
    symbol: ?[]u8 = null,
    type_label: ?[]u8 = null,

    pub fn deinit(self: *InstrumentDetails, allocator: std.mem.Allocator) void {
        if (self.display_name) |value| allocator.free(value);
        if (self.symbol) |value| allocator.free(value);
        if (self.type_label) |value| allocator.free(value);
        self.* = .{};
    }
};

pub fn computePortfolioStats(root: std.json.Value) !PortfolioStats {
    const data = valueFromObjectKeys(root, &.{"data"});
    const portfolio = valueFromObjectKeys(data orelse root, &.{ "clientPortfolio", "portfolio" }) orelse
        valueFromObjectKeys(root, &.{ "clientPortfolio", "portfolio" }) orelse
        data orelse
        root;
    const summary = valueFromObjectKeys(portfolio, &.{ "summary", "totals" }) orelse
        valueFromObjectKeys(data orelse root, &.{ "summary", "totals" }) orelse
        valueFromObjectKeys(root, &.{ "summary", "totals" });

    const positions = arrayFromObjectKeys(portfolio, &.{ "positions", "openPositions", "holdings" }) orelse
        arrayFromObjectKeys(data orelse root, &.{ "positions", "openPositions", "holdings" }) orelse
        arrayFromObjectKeys(root, &.{ "positions", "openPositions", "holdings" }) orelse
        switch (root) {
            .array => |array| array.items,
            else => empty_positions,
        };

    var stats: PortfolioStats = .{
        .cash = pickCash(summary, portfolio, data, root),
    };

    var sum_invested: f64 = 0;
    var sum_market_value: f64 = 0;
    var sum_pnl: f64 = 0;

    for (positions) |position| {
        if (position != .object) continue;

        const invested = numberFromObjectKeys(position, &.{
            "invested",
            "amountInvested",
            "totalInvested",
            "netInvestment",
            "costBasis",
            "initialAmountInDollars",
            "amount",
            "avgOpen",
        }) orelse 0;
        const market_value = numberFromObjectKeys(position, &.{
            "marketValue",
            "currentValue",
            "equity",
            "totalValue",
            "netValue",
            "unitsBaseValueDollars",
            "positionValue",
            "value",
        }) orelse invested;
        const pnl = numberFromObjectKeys(position, &.{
            "profitLoss",
            "pnl",
            "unrealizedPnL",
            "profit",
            "netProfit",
            "unrealizedProfitLoss",
            "totalProfitLoss",
        }) orelse (market_value - invested);
        sum_invested += invested;
        sum_market_value += market_value;
        sum_pnl += pnl;
        stats.positions += 1;

        if (pnl > 0.005) {
            stats.winners += 1;
        } else if (pnl < -0.005) {
            stats.losers += 1;
        } else {
            stats.flat += 1;
        }

        if (market_value > stats.largest_market_value) {
            stats.largest_market_value = market_value;
            stats.largest_label = largestPositionLabel(position);
            stats.largest_instrument_id = largestPositionInstrumentId(position);
        }
    }

    const summary_invested = pickNumber(summary, portfolio, data, root, &.{
        "invested",
        "amountInvested",
        "totalInvested",
        "netInvestment",
        "costBasis",
    });
    const summary_market_value = pickNumber(summary, portfolio, data, root, &.{
        "marketValue",
        "currentValue",
        "equity",
        "totalValue",
        "netValue",
    });
    const summary_pnl = pickNumber(summary, portfolio, data, root, &.{
        "profitLoss",
        "pnl",
        "unrealizedPnL",
        "netProfit",
        "unrealizedProfitLoss",
        "totalProfitLoss",
    });
    const summary_pnl_pct = pickNumber(summary, portfolio, data, root, &.{
        "profitLossPct",
        "profitLossPercentage",
        "pnlPct",
        "returnPct",
        "returnPercentage",
    });

    stats.invested = summary_invested orelse sum_invested;
    stats.market_value = summary_market_value orelse sum_market_value;
    stats.pnl = summary_pnl orelse sum_pnl;
    stats.pnl_pct = summary_pnl_pct orelse if (stats.invested != 0) (stats.pnl / stats.invested) * 100 else null;
    stats.largest_weight_pct = if (stats.market_value != 0) (stats.largest_market_value / stats.market_value) * 100 else null;

    if (stats.positions == 0 and stats.cash == null and stats.invested == 0 and stats.market_value == 0 and stats.pnl == 0) {
        return error.InvalidPortfolioShape;
    }

    return stats;
}

pub fn firstArrayFromResponse(value: std.json.Value) ?[]const std.json.Value {
    switch (value) {
        .array => |array| return array.items,
        else => {},
    }

    const candidates = [_][]const u8{
        "data",
        "items",
        "instruments",
        "instrumentTypes",
        "results",
        "instrumentDisplayDatas",
        "instrumentTypeDatas",
        "instrumentTypesDisplayDatas",
    };
    for (candidates) |key| {
        const field = valueFromObjectKeys(value, &.{key}) orelse continue;
        switch (field) {
            .array => |array| return array.items,
            .object => {
                if (firstArrayFromResponse(field)) |items| return items;
            },
            else => {},
        }
    }

    return null;
}

pub fn firstObjectFromResponse(value: std.json.Value) ?std.json.Value {
    switch (value) {
        .object => |object| {
            const direct_name = object.get("instrumentDisplayName") orelse object.get("displayName") orelse object.get("symbolFull");
            if (direct_name != null) return value;
        },
        else => {},
    }

    const items = firstArrayFromResponse(value) orelse return null;
    for (items) |item| {
        if (item == .object) return item;
    }
    return null;
}

pub fn stringFromObjectKeys(value: std.json.Value, keys: []const []const u8) ?[]const u8 {
    for (keys) |key| {
        const field = valueFromObjectKeys(value, &.{key}) orelse continue;
        switch (field) {
            .string => |string| return string,
            .number_string => |string| return string,
            else => {},
        }
    }
    return null;
}

pub fn intFromObjectKeys(value: std.json.Value, keys: []const []const u8) ?i64 {
    for (keys) |key| {
        const field = valueFromObjectKeys(value, &.{key}) orelse continue;
        if (asI64(field)) |number| return number;
    }
    return null;
}

fn largestPositionLabel(position: std.json.Value) []const u8 {
    return stringFromObjectKeys(position, &.{
        "displayName",
        "instrumentName",
        "symbolFull",
        "symbol",
        "ticker",
        "tickerSymbol",
        "internalSymbolFull",
        "internalSymbol",
        "instrumentDisplayName",
        "assetName",
        "name",
    }) orelse
        nestedString(position, "instrument", &.{
            "displayName",
            "instrumentName",
            "symbolFull",
            "symbol",
            "ticker",
            "tickerSymbol",
            "internalSymbolFull",
            "internalSymbol",
            "name",
        }) orelse
        "";
}

fn largestPositionInstrumentId(position: std.json.Value) ?i64 {
    return intFromObjectKeys(position, &.{
        "instrumentId",
        "instrumentID",
        "instrument_id",
        "assetId",
        "assetID",
        "id",
    }) orelse
        nestedInt(position, "instrument", &.{
            "instrumentId",
            "instrumentID",
            "instrument_id",
            "assetId",
            "assetID",
            "id",
        });
}

fn pickCash(summary: ?std.json.Value, portfolio: std.json.Value, data: ?std.json.Value, root: std.json.Value) ?f64 {
    return pickNumber(summary, portfolio, data, root, &.{
        "cash",
        "cashBalance",
        "availableCash",
        "balance",
        "credit",
    }) orelse
        nestedNumber(summary, "cash", &.{ "amount", "value", "balance", "available", "total" }) orelse
        nestedNumberOnValue(portfolio, "cash", &.{ "amount", "value", "balance", "available", "total" }) orelse
        nestedNumber(data, "cash", &.{ "amount", "value", "balance", "available", "total" }) orelse
        nestedNumber(root, "cash", &.{ "amount", "value", "balance", "available", "total" });
}

fn pickNumber(summary: ?std.json.Value, portfolio: std.json.Value, data: ?std.json.Value, root: std.json.Value, keys: []const []const u8) ?f64 {
    return if (summary) |value| numberFromObjectKeys(value, keys) else null orelse
        numberFromObjectKeys(portfolio, keys) orelse
        if (data) |value| numberFromObjectKeys(value, keys) else null orelse
            numberFromObjectKeys(root, keys);
}

fn nestedNumber(container: ?std.json.Value, key: []const u8, child_keys: []const []const u8) ?f64 {
    const value = container orelse return null;
    return nestedNumberOnValue(value, key, child_keys);
}

fn nestedNumberOnValue(container: std.json.Value, key: []const u8, child_keys: []const []const u8) ?f64 {
    const nested = valueFromObjectKeys(container, &.{key}) orelse return null;
    return numberFromObjectKeys(nested, child_keys);
}

fn nestedString(container: std.json.Value, key: []const u8, child_keys: []const []const u8) ?[]const u8 {
    const nested = valueFromObjectKeys(container, &.{key}) orelse return null;
    return stringFromObjectKeys(nested, child_keys);
}

fn nestedInt(container: std.json.Value, key: []const u8, child_keys: []const []const u8) ?i64 {
    const nested = valueFromObjectKeys(container, &.{key}) orelse return null;
    return intFromObjectKeys(nested, child_keys);
}

fn valueFromObjectKeys(value: std.json.Value, keys: []const []const u8) ?std.json.Value {
    switch (value) {
        .object => |object| {
            for (keys) |key| {
                if (object.get(key)) |field| return field;
            }
            return null;
        },
        else => return null,
    }
}

fn arrayFromObjectKeys(value: std.json.Value, keys: []const []const u8) ?[]const std.json.Value {
    for (keys) |key| {
        const field = valueFromObjectKeys(value, &.{key}) orelse continue;
        switch (field) {
            .array => |array| return array.items,
            else => {},
        }
    }
    return null;
}

fn numberFromObjectKeys(value: std.json.Value, keys: []const []const u8) ?f64 {
    for (keys) |key| {
        const field = valueFromObjectKeys(value, &.{key}) orelse continue;
        if (asF64(field)) |number| return number;
    }
    return null;
}

fn asF64(value: std.json.Value) ?f64 {
    return switch (value) {
        .integer => |integer| @as(f64, @floatFromInt(integer)),
        .float => |float| float,
        .number_string => |number| std.fmt.parseFloat(f64, number) catch null,
        .string => |number| std.fmt.parseFloat(f64, number) catch null,
        else => null,
    };
}

fn asI64(value: std.json.Value) ?i64 {
    return switch (value) {
        .integer => |integer| integer,
        .float => |float| @as(i64, @intFromFloat(float)),
        .number_string => |number| std.fmt.parseInt(i64, number, 10) catch null,
        .string => |number| std.fmt.parseInt(i64, number, 10) catch null,
        else => null,
    };
}

test "compute stats from nested response" {
    const payload =
        \\{
        \\  "data": {
        \\    "portfolio": {
        \\      "summary": {
        \\        "cashBalance": 100.0
        \\      },
        \\      "positions": [
        \\        {
        \\          "displayName": "AAPL",
        \\          "instrumentId": 42,
        \\          "amountInvested": 1000.0,
        \\          "marketValue": 1250.0,
        \\          "profitLoss": 250.0
        \\        },
        \\        {
        \\          "displayName": "TSLA",
        \\          "instrumentId": 77,
        \\          "amountInvested": 500.0,
        \\          "marketValue": 450.0,
        \\          "profitLoss": -50.0
        \\        }
        \\      ]
        \\    }
        \\  }
        \\}
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const stats = try computePortfolioStats(parsed.value);

    try std.testing.expectEqual(@as(usize, 2), stats.positions);
    try std.testing.expectApproxEqAbs(@as(f64, 100), stats.cash.?, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 1500), stats.invested, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 1700), stats.market_value, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 200), stats.pnl, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.333333), stats.pnl_pct.?, 0.0001);
    try std.testing.expectEqual(@as(usize, 1), stats.winners);
    try std.testing.expectEqual(@as(usize, 1), stats.losers);
    try std.testing.expectEqual(@as(usize, 0), stats.flat);
    try std.testing.expectEqualStrings("AAPL", stats.largest_label);
}

test "compute stats from root array" {
    const payload =
        \\[
        \\  {
        \\    "symbol": "MSFT",
        \\    "invested": 200,
        \\    "currentValue": 260
        \\  },
        \\  {
        \\    "symbol": "NVDA",
        \\    "invested": 300,
        \\    "currentValue": 390
        \\  }
        \\]
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const stats = try computePortfolioStats(parsed.value);

    try std.testing.expectEqual(@as(usize, 2), stats.positions);
    try std.testing.expectApproxEqAbs(@as(f64, 500), stats.invested, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 650), stats.market_value, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 150), stats.pnl, 0.0001);
    try std.testing.expectEqualStrings("NVDA", stats.largest_label);
}

test "compute stats from current clientPortfolio shape" {
    const payload =
        \\{
        \\  "clientPortfolio": {
        \\    "credit": 250.0,
        \\    "unrealizedPnL": 55.0,
        \\    "positions": [
        \\      {
        \\        "instrumentId": 101,
        \\        "initialAmountInDollars": 1000.0,
        \\        "unitsBaseValueDollars": 1035.0,
        \\        "unrealizedPnL": 35.0
        \\      },
        \\      {
        \\        "instrumentId": 202,
        \\        "initialAmountInDollars": 500.0,
        \\        "unitsBaseValueDollars": 520.0,
        \\        "unrealizedPnL": 20.0
        \\      }
        \\    ]
        \\  }
        \\}
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const stats = try computePortfolioStats(parsed.value);

    try std.testing.expectEqual(@as(usize, 2), stats.positions);
    try std.testing.expectApproxEqAbs(@as(f64, 250), stats.cash.?, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 1500), stats.invested, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 1555), stats.market_value, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f64, 55), stats.pnl, 0.0001);
    try std.testing.expectEqual(@as(i64, 101), stats.largest_instrument_id.?);
}

test "compute stats from nested instrument object" {
    const payload =
        \\{
        \\  "clientPortfolio": {
        \\    "positions": [
        \\      {
        \\        "unitsBaseValueDollars": 1000.0,
        \\        "instrument": {
        \\          "id": 314,
        \\          "displayName": "QQQ"
        \\        }
        \\      }
        \\    ]
        \\  }
        \\}
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const stats = try computePortfolioStats(parsed.value);

    try std.testing.expectEqualStrings("QQQ", stats.largest_label);
    try std.testing.expectEqual(@as(i64, 314), stats.largest_instrument_id.?);
}

test "first object from metadata response" {
    const payload =
        \\{
        \\  "data": [
        \\    {
        \\      "instrumentDisplayName": "SPY",
        \\      "instrumentTypeId": 7
        \\    }
        \\  ]
        \\}
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const metadata = firstObjectFromResponse(parsed.value).?;
    try std.testing.expectEqualStrings("SPY", stringFromObjectKeys(metadata, &.{"instrumentDisplayName"}).?);
    try std.testing.expectEqual(@as(i64, 7), intFromObjectKeys(metadata, &.{"instrumentTypeId"}).?);
}

test "first object from instrument display datas response" {
    const payload =
        \\{
        \\  "instrumentDisplayDatas": [
        \\    {
        \\      "instrumentID": 4238,
        \\      "instrumentDisplayName": "Vanguard S&P 500 ETF",
        \\      "instrumentTypeID": 6,
        \\      "symbolFull": "VOO"
        \\    }
        \\  ]
        \\}
    ;

    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, payload, .{});
    defer parsed.deinit();

    const metadata = firstObjectFromResponse(parsed.value).?;
    try std.testing.expectEqualStrings("Vanguard S&P 500 ETF", stringFromObjectKeys(metadata, &.{"instrumentDisplayName"}).?);
    try std.testing.expectEqualStrings("VOO", stringFromObjectKeys(metadata, &.{"symbolFull"}).?);
    try std.testing.expectEqual(@as(i64, 6), intFromObjectKeys(metadata, &.{"instrumentTypeID"}).?);
}
