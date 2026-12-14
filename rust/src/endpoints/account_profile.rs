//! Read-only account profile (uid / nickname / avatar) for the signed-in
//! Fanqie account. Uses the website user-info endpoint the book source relies
//! on (`fanqienovel.com/api/user/info/v2`) with the sessionid cookie.
//!
//! Only this small projection is returned; the raw payload is not forwarded.

use serde::Deserialize;
use serde_json::{json, Value};

use crate::dispatch::{Request, Response};
use crate::endpoints::Ctx;
use crate::upstream::http::account_transport;

const PROFILE_URL: &str = "https://fanqienovel.com/api/user/info/v2?aid=1967";
const RESPONSE_LIMIT: usize = 2 * 1024 * 1024;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ProfileRequest {
    cookie: String,
}

fn response(status: u16, payload: Value) -> Response {
    let mut response = Response::json(status, &payload);
    response
        .headers
        .push(("cache-control".into(), "no-store".into()));
    response
}

fn failure(status: u16, message: &str) -> Response {
    response(status, json!({ "code": -1, "message": message }))
}

fn has_session(cookie: &str) -> bool {
    cookie.split(';').any(|part| {
        part.trim().split_once('=').is_some_and(|(key, value)| {
            matches!(key, "sessionid" | "sessionid_ss" | "sid_tt") && !value.is_empty()
        })
    })
}

fn text_of(value: &Value) -> String {
    match value {
        Value::String(s) => s.trim().to_string(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

/// First numeric id among the common field spellings (mirrors `fqMyUid`).
fn find_uid(data: &Value) -> String {
    for key in ["user_id", "uid", "id", "userId", "user_id_str", "uidStr"] {
        let candidate = text_of(data.get(key).unwrap_or(&Value::Null));
        if !candidate.is_empty()
            && candidate.len() >= 5
            && candidate.bytes().all(|b| b.is_ascii_digit())
        {
            return candidate;
        }
    }
    String::new()
}

fn find_text(data: &Value, keys: &[&str]) -> String {
    for key in keys {
        let candidate = text_of(data.get(*key).unwrap_or(&Value::Null));
        if !candidate.is_empty() {
            return candidate;
        }
    }
    String::new()
}

pub async fn handle(_ctx: &Ctx, req: &Request) -> Response {
    if req.method != "POST" {
        let mut resp = failure(405, "请使用 POST 读取账号资料");
        resp.headers.push(("allow".into(), "POST".into()));
        return resp;
    }
    if req.body.len() > crate::dispatch::ACCOUNT_REQUEST_BODY_LIMIT || !req.query.is_empty() {
        return failure(400, "账号资料读取参数无效或过长");
    }
    let input: ProfileRequest = match serde_json::from_slice(&req.body) {
        Ok(input) => input,
        Err(_) => return failure(400, "账号资料读取参数无效"),
    };
    let cookie = input.cookie.trim();
    if cookie.is_empty()
        || cookie.len() > 12 * 1024
        || !cookie.bytes().all(|b| (0x20..=0x7e).contains(&b))
        || !has_session(cookie)
    {
        return failure(400, "未取得有效登录态，请重新登录");
    }

    let client = match account_transport() {
        Ok(client) => client,
        Err(_) => return failure(503, "无法初始化连接，请稍后重试"),
    };
    let headers = vec![
        ("Cookie".to_string(), cookie.to_owned()),
        (
            "User-Agent".to_string(),
            "Mozilla/5.0 (Linux; Android 13; zh_CN) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36".to_string(),
        ),
        ("Referer".to_string(), "https://fanqienovel.com/".to_string()),
    ];
    let upstream = match client
        .request_bounded("GET", PROFILE_URL, &headers, RESPONSE_LIMIT)
        .await
    {
        Ok(upstream) => upstream,
        Err(_) => return failure(502, "无法读取账号资料，请稍后重试"),
    };
    if upstream.status != 200 {
        return failure(502, "账号资料接口暂不可用");
    }
    let payload: Value = match serde_json::from_slice(&upstream.body) {
        Ok(value) => value,
        Err(_) => return failure(502, "账号资料响应格式不受支持"),
    };
    if payload.get("code").and_then(Value::as_i64) != Some(0) {
        return failure(401, "登录态已失效，请重新登录");
    }
    let data = payload.get("data").unwrap_or(&payload);
    let uid = find_uid(data);
    let name = find_text(data, &["name", "user_name", "nickname", "userName"]);
    let avatar = find_text(
        data,
        &[
            "avatar",
            "avatar_url",
            "avatar_uri",
            "user_avatar",
            "avatarUrl",
        ],
    );
    response(
        200,
        json!({
            "code": 0,
            "uid": uid,
            "name": name,
            "avatar": avatar,
        }),
    )
}
