//! Every address the server answers, and who may use it. An address that isn't here doesn't exist.

pub enum Route<'a> {
    /// For anyone.
    Health,
    /// Needs a phone that signed in with Cloudflare Access and that the operator registered, which also
    /// says whose records it is about.
    Device(Device<'a>),
    /// Needs a person who signed in with Cloudflare Access, and the operator's key.
    Operator(Operator<'a>),
    /// Needs a person who signed in for Claude with Cloudflare Access, whom the operator linked to a user,
    /// and that user's yes from a phone.
    Claude,
    /// For anyone: where Claude signs in for `Claude`. See claude.rs.
    ClaudeSignsIn,
    /// `Claude` only takes messages. It never sends any by itself.
    NoStream,
}

pub enum Device<'a> {
    Sync,
    Export,
    List,
    Revoke(&'a str),
    DeleteAccount,
    /// Whether Claude may look, and at what. Only a phone can say so.
    Claude,
    ShareWithClaude,
    StopClaude,
}

pub enum Operator<'a> {
    Status,
    RegisterDevice,
    BackUp,
    Restore,
    SwitchStore(&'a str),
    DeleteStore(&'a str),
    RevokeDevice(&'a str),
    /// Whoever signed in for this request is this user from now on, when they come with Claude.
    LinkPerson(&'a str),
    UnlinkPerson(&'a str),
}

/// Claude asks for this with the path of its route at the end, and some versions without it.
const SIGNS_IN: &str = "/.well-known/oauth-protected-resource";
pub const CLAUDE: &str = "/v1/mcp";

/// The route, and its name for the log.
pub fn find<'a>(method: &str, path: &'a str) -> Option<(&'static str, Route<'a>)> {
    use Route as R;
    if let ("GET", Some("" | CLAUDE)) = (method, path.strip_prefix(SIGNS_IN)) {
        return Some(("GET oauth-protected-resource", R::ClaudeSignsIn));
    }
    let parts: Vec<&str> = path.strip_prefix("/v1/")?.split('/').collect();
    if parts.contains(&"") {
        return None;
    }
    Some(match (method, parts.as_slice()) {
        ("GET", ["health"]) => ("GET /v1/health", R::Health),
        ("POST", ["sync"]) => ("POST /v1/sync", R::Device(Device::Sync)),
        ("GET", ["export"]) => ("GET /v1/export", R::Device(Device::Export)),
        ("GET", ["devices"]) => ("GET /v1/devices", R::Device(Device::List)),
        ("DELETE", ["devices", id]) => ("DELETE /v1/devices/{id}", R::Device(Device::Revoke(id))),
        ("DELETE", ["account"]) => ("DELETE /v1/account", R::Device(Device::DeleteAccount)),
        ("GET", ["claude"]) => ("GET /v1/claude", R::Device(Device::Claude)),
        ("PUT", ["claude"]) => ("PUT /v1/claude", R::Device(Device::ShareWithClaude)),
        ("DELETE", ["claude"]) => ("DELETE /v1/claude", R::Device(Device::StopClaude)),
        ("POST", ["mcp"]) => ("POST /v1/mcp", R::Claude),
        ("GET" | "DELETE", ["mcp"]) => ("no stream /v1/mcp", R::NoStream),
        ("GET", ["ops", "status"]) => ("GET /v1/ops/status", R::Operator(Operator::Status)),
        ("POST", ["ops", "devices"]) => (
            "POST /v1/ops/devices",
            R::Operator(Operator::RegisterDevice),
        ),
        ("POST", ["ops", "backups"]) => ("POST /v1/ops/backups", R::Operator(Operator::BackUp)),
        ("POST", ["ops", "restores"]) => ("POST /v1/ops/restores", R::Operator(Operator::Restore)),
        ("PUT", ["ops", "users", id, "store"]) => (
            "PUT /v1/ops/users/{id}/store",
            R::Operator(Operator::SwitchStore(id)),
        ),
        ("PUT", ["ops", "users", id, "person"]) => (
            "PUT /v1/ops/users/{id}/person",
            R::Operator(Operator::LinkPerson(id)),
        ),
        ("DELETE", ["ops", "users", id, "person"]) => (
            "DELETE /v1/ops/users/{id}/person",
            R::Operator(Operator::UnlinkPerson(id)),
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
