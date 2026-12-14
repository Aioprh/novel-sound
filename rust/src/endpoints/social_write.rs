//! Account-bound paragraph-comment (段评) write endpoints.
//!
//! Unlike the device-signed playlet writes in `comments.rs`, paragraph
//! comments are posted **as the signed-in reader**: the upstream requires the
//! account's `sessionid` cookie in addition to the standard request signature.
//! This mirrors the book-source protocol (`fqDpAddReq` / `fqDpReplyReq` /
//! `fqDpLikeReq` / `fqDpDelReq`) verified against the official client.
//!
//! Transport and signing follow `account_library.rs`: a request-scoped device
//! is taken from the pool, its ids fill the public query bag, `sign::Manager`
//! produces the Ladon/Gorgon/Argus headers over that query + body, and the
//! cookie is injected manually. Cookie-bearing writes never enter retries.
//!
//! Every upstream path/method/field below is fixed by the inspected protocol;
//! no caller-provided URL, path, method or header is ever accepted.

use serde::Deserialize;
use serde_json::{json, Value};

use crate::dispatch::{Request, Response};
use crate::endpoints::Ctx;
use crate::sign::Manager;
use crate::upstream::http::account_transport;

const RESPONSE_LIMIT: usize = 2 * 1024 * 1024;
/// Book-source `fqDpSignedDesc` posts to the reading host.
const ORIGIN: &str = "https://reading.snssdk.com";

const ADD_PATH: &str = "/novel/commentapi/comment/add/v1/";
const REPLY_PATH: &str = "/novel/commentapi/reply/add/v1/";
const ACTION_PATH: &str = "/novel/commentapi/comment/do_action/v1/";
const DELETE_PATH: &str = "/novel/commentapi/comment/del/v1/";

/// The four paragraph-comment mutations the reader exposes.
#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
enum Action {
    /// New top-level paragraph comment (`fqDpAddReq`).
    Add,
    /// Reply to a comment or to another reply (`fqDpReplyReq`).
    Reply,
    /// Like / cancel-like a comment or reply (`fqDpLikeReq`, do_action).
    Digg,
    /// Delete own comment or reply (`fqDpDelReq`).
    Delete,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WriteRequest {
    cookie: String,
    action: Action,
    #[serde(default)]
    device_id: String,
    #[serde(default)]
    book_id: String,
    /// Chapter item id: the `group_id` of the comment thread.
    #[serde(default)]
    item_id: String,
    /// 0-based body paragraph index (body text, title excluded).
    #[serde(default)]
    para_index: i64,
    /// Snapshot of the anchored paragraph text (发评 para_content).
    #[serde(default)]
    para_content: String,
    /// Comment body (add / reply).
    #[serde(default)]
    text: String,
    /// Target comment id (reply / digg / delete).
    #[serde(default)]
    comment_id: String,
    #[serde(default)]
    reply_to_user_id: String,
    #[serde(default)]
    reply_to_reply_id: String,
    /// Like (true) or cancel-like (false) for `digg`.
    #[serde(default = "default_true")]
    liked: bool,
    /// Target is a reply rather than a top-level comment (digg / delete).
    #[serde(default)]
    is_reply: bool,
    /// Chapter-level comment rather than paragraph comment (digg / delete).
    #[serde(default)]
    is_chapter: bool,
}

fn default_true() -> bool {
    true
}

fn response(status: u16, payload: Value) -> Response {
    let mut response = Response::json(status, &payload);
    response
        .headers
        .push(("access-control-allow-origin".into(), "*".into()));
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

fn numeric_id(value: &str) -> bool {
    !value.is_empty() && value.len() <= 19 && value.bytes().all(|b| b.is_ascii_digit())
}

/// Shared `business_param` for the write bodies. The official client sends the
/// same minimal object for add/reply/digg; `para_content` and positions are
/// added only by the add request.
fn business_param(book_id: &str) -> Value {
    json!({
        "book_id": book_id,
        "item_version": "1",
        "is_confirm_request": false,
        "read_item_cnt": 0,
        "score": 0,
    })
}

fn build_body(input: &WriteRequest) -> Value {
    match input.action {
        Action::Add => {
            // fqDpAddReq: pos/pos_v1 pin the paragraph by container index.
            let pos = json!({
                "start_container_index": input.para_index,
                "end_container_index": input.para_index,
                "start_element_index": 0,
                "end_element_index": 0,
                "start_element_offset": 0,
                "end_element_offset": 0,
            });
            let mut business = business_param(&input.book_id);
            business["para_content"] = json!(input.para_content);
            business["pos"] = pos.clone();
            business["pos_v1"] = pos;
            json!({
                "aid": 1967,
                "group_id": input.item_id,
                "data_type": 1,
                "group_type": 0,
                "comment_type": 0,
                "commit_source": 2,
                "business_param": business,
                "text": input.text,
            })
        }
        Action::Reply => {
            let reply_id = if input.reply_to_reply_id.is_empty() {
                "0".to_string()
            } else {
                input.reply_to_reply_id.clone()
            };
            json!({
                "aid": 1967,
                "group_id": input.item_id,
                "data_type": 1,
                "group_type": 0,
                "commit_source": 8,
                "reply_to_comment_id": input.comment_id,
                "reply_to_userid": input.reply_to_user_id,
                "reply_to_replyid": reply_id,
                "reply_to_reply_id": reply_id,
                "business_param": business_param(&input.book_id),
                "text": input.text,
            })
        }
        Action::Digg => {
            // comment_type:1 = Paragraph, 0 = Chapter (fqDpLikeReq).
            // object_type:2 = Comment, 8 = Reply.
            // action_type:3 = Like, 4 = CancelLike.
            json!({
                "object_id": input.comment_id,
                "object_type": if input.is_reply { 8 } else { 2 },
                "action_type": if input.liked { 3 } else { 4 },
                "comment_type": if input.is_chapter { 0 } else { 1 },
                "business_param": business_param(&input.book_id),
            })
        }
        Action::Delete => {
            // data_type:4 = Comment, 9 = Reply; service_id:1 = paragraph,
            // 0 = chapter (fqDpDelReq).
            json!({
                "object_id": input.comment_id,
                "comment_id": input.comment_id,
                "aid": 1967,
                "data_type": if input.is_reply { 9 } else { 4 },
                "service_id": if input.is_chapter { 0 } else { 1 },
            })
        }
    }
}

pub async fn handle(ctx: &Ctx, req: &Request) -> Response {
    if !req.method.eq_ignore_ascii_case("POST") {
        let mut response = failure(405, "请使用 POST 提交段评操作");
        response.headers.push(("allow".into(), "POST".into()));
        return response;
    }
    if req.body.len() > crate::dispatch::ACCOUNT_REQUEST_BODY_LIMIT || !req.query.is_empty() {
        return failure(400, "段评操作参数无效或过长");
    }
    let input: WriteRequest = match serde_json::from_slice(&req.body) {
        Ok(input) => input,
        Err(_) => return failure(400, "段评操作参数无效"),
    };

    let cookie = input.cookie.trim();
    if cookie.is_empty()
        || cookie.len() > 12 * 1024
        || !cookie.bytes().all(|b| (0x20..=0x7e).contains(&b))
        || !has_session(cookie)
    {
        return failure(401, "未取得有效登录态，请先登录番茄");
    }
    if input.book_id.len() > 64
        || input.item_id.len() > 64
        || input.comment_id.len() > 64
        || input.reply_to_user_id.len() > 64
        || input.reply_to_reply_id.len() > 64
        || input.para_content.chars().count() > 4000
        || input.text.chars().count() > 500
        || input.para_index < 0
        || input.para_index > 100_000
        || !input.device_id.is_empty() && !numeric_id(&input.device_id)
    {
        return failure(400, "段评操作参数超出允许范围");
    }
    // Text-bearing actions need content; id-bearing actions need a target.
    match input.action {
        Action::Add | Action::Reply => {
            if input.text.trim().is_empty() || input.item_id.is_empty() {
                return failure(400, "缺少正文或章节标识");
            }
        }
        Action::Digg | Action::Delete => {
            if input.comment_id.is_empty() || !numeric_id(&input.comment_id) {
                return failure(400, "缺少有效的评论标识");
            }
        }
    }

    // One pinned identity for the whole write. Cookie-bearing writes never
    // rotate devices or enter retries.
    let device = match input.device_id.is_empty() {
        true => ctx.pool.get().await,
        false => ctx.pool.get_by_id(&input.device_id).await,
    };
    let device = match device {
        Ok(device) => device,
        Err(_) => return failure(503, "操作所需设备不可用，请稍后重试"),
    };

    let path = match input.action {
        Action::Add => ADD_PATH,
        Action::Reply => REPLY_PATH,
        Action::Digg => ACTION_PATH,
        Action::Delete => DELETE_PATH,
    };
    let body = serde_json::to_vec(&build_body(&input))
        .map_err(|e| e.to_string())
        .ok();
    let body = match body {
        Some(body) => body,
        None => return failure(500, "无法构造段评请求"),
    };

    let mut url = match reqwest::Url::parse(&format!("{ORIGIN}{path}")) {
        Ok(url) => url,
        Err(_) => return failure(500, "段评接口配置无效"),
    };
    // 完整公共参数袋：书源 fqDpAddReq 发送的是完整 fqCommonParams，短剧评论
    // 写入也走 reading724_params；只带少数参数会被上游判为「参数错误」。
    // 设备占位符用本次 pinned 设备的真实 id 填充。
    let params: Vec<(String, String)> = crate::endpoints::base::reading724_params()
        .into_iter()
        .map(|(k, v)| match k.as_str() {
            "iid" => (k, device.install_id.clone()),
            "device_id" => (k, device.device_id.clone()),
            _ => (k, v),
        })
        .collect();
    url.query_pairs_mut()
        .extend_pairs(params.iter().map(|(k, v)| (k.as_str(), v.as_str())));

    let client = match account_transport() {
        Ok(client) => client,
        Err(_) => return failure(503, "无法初始化连接，请稍后重试"),
    };
    let mut headers = Manager::new().generate_headers(url.query().unwrap_or(""), Some(&body));
    headers.push(("Cookie".into(), cookie.to_owned()));
    headers.push((
        "User-Agent".into(),
        crate::upstream::client::DEFAULT_USER_AGENT.into(),
    ));
    headers.push((
        "Content-Type".into(),
        "application/json; charset=utf-8".into(),
    ));

    let upstream = match client
        .request_body_bounded("POST", url.as_str(), &headers, body, RESPONSE_LIMIT)
        .await
    {
        Ok(upstream) => upstream,
        Err(_) => return failure(502, "无法提交段评操作，请稍后重试"),
    };
    let payload: Value = match serde_json::from_slice(&upstream.body) {
        Ok(payload) => payload,
        Err(_) => {
            return response(
                200,
                json!({
                    "code": -1,
                    "message": "上游响应不是有效的 JSON",
                    "upstream_status": upstream.status,
                }),
            )
        }
    };
    response(
        200,
        json!({
            "code": payload.get("code").cloned().unwrap_or(json!(-1)),
            "message": payload.get("message")
                .or_else(|| payload.get("StatusMessage"))
                .cloned()
                .unwrap_or(json!("")),
            "upstream_status": upstream.status,
            "payload": payload,
        }),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn base(action: Action) -> WriteRequest {
        WriteRequest {
            cookie: "sessionid=test".to_string(),
            action,
            device_id: String::new(),
            book_id: "123".to_string(),
            item_id: "456".to_string(),
            para_index: 7,
            para_content: "正文段落".to_string(),
            text: "写得真好".to_string(),
            comment_id: "789".to_string(),
            reply_to_user_id: "u1".to_string(),
            reply_to_reply_id: String::new(),
            liked: true,
            is_reply: false,
            is_chapter: false,
        }
    }

    #[test]
    fn add_body_matches_book_source_protocol() {
        let body = build_body(&base(Action::Add));
        assert_eq!(body["aid"], json!(1967));
        assert_eq!(body["group_id"], json!("456"));
        assert_eq!(body["data_type"], json!(1));
        assert_eq!(body["group_type"], json!(0));
        assert_eq!(body["comment_type"], json!(0));
        assert_eq!(body["commit_source"], json!(2));
        assert_eq!(body["text"], json!("写得真好"));
        assert_eq!(body["business_param"]["book_id"], json!("123"));
        assert_eq!(body["business_param"]["item_version"], json!("1"));
        assert_eq!(body["business_param"]["para_content"], json!("正文段落"));
        assert_eq!(
            body["business_param"]["pos"]["start_container_index"],
            json!(7)
        );
        assert_eq!(
            body["business_param"]["pos_v1"]["end_container_index"],
            json!(7)
        );
    }

    #[test]
    fn reply_body_uses_commit_source_8_and_defaults_reply_id() {
        let body = build_body(&base(Action::Reply));
        assert_eq!(body["commit_source"], json!(8));
        assert_eq!(body["data_type"], json!(1));
        assert_eq!(body["reply_to_comment_id"], json!("789"));
        assert_eq!(body["reply_to_userid"], json!("u1"));
        assert_eq!(body["reply_to_replyid"], json!("0"));
        assert_eq!(body["reply_to_reply_id"], json!("0"));
    }

    #[test]
    fn digg_body_maps_actions_and_targets() {
        let liked = build_body(&base(Action::Digg));
        assert_eq!(liked["object_type"], json!(2));
        assert_eq!(liked["action_type"], json!(3));
        assert_eq!(liked["comment_type"], json!(1));
        assert_eq!(liked["object_id"], json!("789"));

        let mut reply = base(Action::Digg);
        reply.is_reply = true;
        reply.liked = false;
        reply.is_chapter = true;
        let body = build_body(&reply);
        assert_eq!(body["object_type"], json!(8));
        assert_eq!(body["action_type"], json!(4));
        assert_eq!(body["comment_type"], json!(0));
    }

    #[test]
    fn delete_body_maps_comment_and_reply_types() {
        let comment = build_body(&base(Action::Delete));
        assert_eq!(comment["data_type"], json!(4));
        assert_eq!(comment["service_id"], json!(1));
        assert_eq!(comment["comment_id"], json!("789"));

        let mut reply = base(Action::Delete);
        reply.is_reply = true;
        reply.is_chapter = true;
        let body = build_body(&reply);
        assert_eq!(body["data_type"], json!(9));
        assert_eq!(body["service_id"], json!(0));
    }

    #[test]
    fn session_cookie_validation() {
        assert!(has_session("a=b; sessionid=xyz; c=d"));
        assert!(has_session("sessionid_ss=xyz"));
        assert!(has_session("sid_tt=xyz"));
        assert!(!has_session("a=b; c=d"));
        assert!(!has_session("sessionid="));
    }
}
