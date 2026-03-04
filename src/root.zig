const app = @import("app.zig");
const domain = @import("domain.zig");
const ui = @import("ui.zig");

pub const CliAction = app.CliAction;
pub const Io = ui.Io;
pub const RunOptions = app.RunOptions;
pub const InstrumentDetails = domain.InstrumentDetails;
pub const PortfolioStats = domain.PortfolioStats;

pub const parseCliAction = app.parseCliAction;
pub const printError = ui.printError;
pub const printTitle = ui.printTitle;
pub const printUsage = ui.printUsage;
pub const runLogin = app.runLogin;
pub const runLogout = app.runLogout;
pub const runStatus = app.runStatus;
pub const runTuiWithOptions = app.runTuiWithOptions;
pub const runWithOptions = app.runWithOptions;

test {
    _ = @import("app.zig");
    _ = @import("api.zig");
    _ = @import("credentials.zig");
    _ = @import("domain.zig");
    _ = @import("ui.zig");
}
