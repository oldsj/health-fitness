//! Every address the server answers, and who may use it. An address that isn't here doesn't exist.

pub enum Route<'a> {
    Open(Open),
    /// Needs a device's token, which also says whose records it is about.
    Device(Device<'a>),
    /// Needs a person who signed in with Cloudflare Access, and the operator's key.
    Operator(Operator<'a>),
}

pub enum Open {
    Health,
    Pair,
}

pub enum Device<'a> {
    Sync,
    Export,
    List,
    Revoke(&'a str),
    DeleteAccount,
}

pub enum Operator<'a> {
    Status,
    MakeCode,
    BackUp,
    Restore,
    SwitchStore(&'a str),
    DeleteStore(&'a str),
    RevokeDevice(&'a str),
}

/// The route, and its name for the log.
pub fn find<'a>(method: &str, path: &'a str) -> Option<(&'static str, Route<'a>)> {
    use Route as R;
    let parts: Vec<&str> = path.strip_prefix("/v1/")?.split('/').collect();
    if parts.contains(&"") {
        return None;
    }
    Some(match (method, parts.as_slice()) {
        ("GET", ["health"]) => ("GET /v1/health", R::Open(Open::Health)),
        ("POST", ["pair"]) => ("POST /v1/pair", R::Open(Open::Pair)),
        ("POST", ["sync"]) => ("POST /v1/sync", R::Device(Device::Sync)),
        ("GET", ["export"]) => ("GET /v1/export", R::Device(Device::Export)),
        ("GET", ["devices"]) => ("GET /v1/devices", R::Device(Device::List)),
        ("DELETE", ["devices", id]) => ("DELETE /v1/devices/{id}", R::Device(Device::Revoke(id))),
        ("DELETE", ["account"]) => ("DELETE /v1/account", R::Device(Device::DeleteAccount)),
        ("GET", ["ops", "status"]) => ("GET /v1/ops/status", R::Operator(Operator::Status)),
        ("POST", ["ops", "pairing-codes"]) => (
            "POST /v1/ops/pairing-codes",
            R::Operator(Operator::MakeCode),
        ),
        ("POST", ["ops", "backups"]) => ("POST /v1/ops/backups", R::Operator(Operator::BackUp)),
        ("POST", ["ops", "restores"]) => ("POST /v1/ops/restores", R::Operator(Operator::Restore)),
        ("PUT", ["ops", "users", id, "store"]) => (
            "PUT /v1/ops/users/{id}/store",
            R::Operator(Operator::SwitchStore(id)),
        ),
        ("DELETE", ["ops", "stores", id]) => (
            "DELETE /v1/ops/stores/{id}",
            R::Operator(Operator::DeleteStore(id)),
        ),
        ("DELETE", ["ops", "devices", id]) => (
            "DELETE /v1/ops/devices/{id}",
            R::Operator(Operator::RevokeDevice(id)),
        ),
        _ => return None,
    })
}
