//! Bounded native display model. Original HTML/RTF stays in Rust for actions.
//! Does not invoke WebKit or NSAttributedString's HTML importer.
use crate::clipboard::color::ParsedColor;
use crate::rich_card_assets::RichRenderPayload;
use scraper::{ElementRef, Html, Node, Selector};
use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::f64::consts::PI;
use std::sync::LazyLock;

#[derive(Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Run {
    text: String,
    bold: bool,
    italic: bool,
    underline: bool,
    mono: bool,
    color: String,
    background: String,
    size: f64,
    image: String,
    #[serde(skip_serializing_if = "is_false")]
    strike: bool,
    #[serde(skip_serializing_if = "is_zero")]
    image_width: f64,
    #[serde(skip_serializing_if = "is_zero")]
    image_height: f64,
}
fn is_zero(value: &f64) -> bool {
    *value == 0.0
}
fn is_false(value: &bool) -> bool {
    !*value
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CellSpan {
    column: usize,
    column_span: usize,
    row_span: usize,
}
#[derive(Default, Serialize)]
pub(super) struct Block {
    runs: Vec<Run>,
    rows: Vec<Vec<Vec<Run>>>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    spans: Vec<Vec<CellSpan>>,
}
struct Budget {
    chars: usize,
    runs: usize,
    windows: bool,
    class_styles: HashMap<String, Vec<(String, String)>>,
}
fn strip_important(value: &str) -> &str {
    let trimmed = value.trim();
    if let Some((head, tail)) = trimmed.rsplit_once('!') {
        if tail.trim().eq_ignore_ascii_case("important") {
            return head.trim_end();
        }
    }
    trimmed
}

fn parse_srgb_channel(token: &str) -> Option<f64> {
    if let Some(percent) = token.strip_suffix('%') {
        let value = percent.trim().parse::<f64>().ok()?;
        return value.is_finite().then_some((value / 100.0).clamp(0.0, 1.0));
    }
    let value = token.trim().parse::<f64>().ok()?;
    value.is_finite().then_some(value.clamp(0.0, 1.0))
}

fn parse_css_alpha(token: Option<&str>) -> Option<f64> {
    let Some(token) = token else {
        return Some(1.0);
    };
    parse_srgb_channel(token)
}

fn parse_css_angle_deg(token: &str) -> Option<f64> {
    let (raw, factor) = if let Some(v) = token.strip_suffix("deg") {
        (v, 1.0)
    } else if let Some(v) = token.strip_suffix("turn") {
        (v, 360.0)
    } else if let Some(v) = token.strip_suffix("rad") {
        (v, 180.0 / PI)
    } else if let Some(v) = token.strip_suffix("grad") {
        (v, 0.9)
    } else {
        (token, 1.0)
    };
    let value = raw.trim().parse::<f64>().ok()?;
    value
        .is_finite()
        .then_some((value * factor).rem_euclid(360.0))
}

fn linear_to_srgb_u8(linear: f64) -> u8 {
    let clamped = linear.clamp(0.0, 1.0);
    let encoded = if clamped <= 0.0031308 {
        12.92 * clamped
    } else {
        1.055 * clamped.powf(1.0 / 2.4) - 0.055
    };
    (encoded.clamp(0.0, 1.0) * 255.0).round() as u8
}

fn parse_modern_css_color(raw: &str) -> Option<ParsedColor> {
    let value = raw.trim();
    let open = value.find('(')?;
    let close = value.rfind(')')?;
    if close != value.len() - 1 || open == 0 {
        return None;
    }
    let name = value[..open].trim().to_ascii_lowercase();
    let inner = value[open + 1..close].trim();
    let slash_parts: Vec<&str> = inner.split('/').map(str::trim).collect();
    if slash_parts.len() > 2 || slash_parts.iter().any(|part| part.is_empty()) {
        return None;
    }
    let tokens: Vec<&str> = slash_parts[0].split_whitespace().collect();
    let alpha = parse_css_alpha(slash_parts.get(1).copied())?;
    match name.as_str() {
        "color" => {
            if tokens.len() != 4 || !tokens[0].eq_ignore_ascii_case("srgb") {
                return None;
            }
            Some(ParsedColor {
                r: (parse_srgb_channel(tokens[1])? * 255.0).round() as u8,
                g: (parse_srgb_channel(tokens[2])? * 255.0).round() as u8,
                b: (parse_srgb_channel(tokens[3])? * 255.0).round() as u8,
                a: alpha,
            })
        }
        "oklch" => {
            if tokens.len() != 3 {
                return None;
            }
            let l = parse_srgb_channel(tokens[0])?;
            let c = if let Some(percent) = tokens[1].strip_suffix('%') {
                let value = percent.trim().parse::<f64>().ok()?;
                if !value.is_finite() {
                    return None;
                }
                (value / 100.0 * 0.4).max(0.0)
            } else {
                let value = tokens[1].parse::<f64>().ok()?;
                if !value.is_finite() {
                    return None;
                }
                value.max(0.0)
            };
            let h_rad = if tokens[2].eq_ignore_ascii_case("none") {
                0.0
            } else {
                parse_css_angle_deg(tokens[2])? * PI / 180.0
            };
            let a_lab = c * h_rad.cos();
            let b_lab = c * h_rad.sin();
            let l_ = l + 0.396_337_777_4 * a_lab + 0.215_803_757_3 * b_lab;
            let m_ = l - 0.105_561_345_8 * a_lab - 0.063_854_172_8 * b_lab;
            let s_ = l - 0.089_484_177_5 * a_lab - 1.291_485_548_0 * b_lab;
            let l3 = l_ * l_ * l_;
            let m3 = m_ * m_ * m_;
            let s3 = s_ * s_ * s_;
            let r_lin = 4.076_741_662_1 * l3 - 3.307_711_591_3 * m3 + 0.230_969_929_2 * s3;
            let g_lin = -1.268_438_004_6 * l3 + 2.609_757_401_1 * m3 - 0.341_319_396_5 * s3;
            let b_lin = -0.004_196_086_3 * l3 - 0.703_418_614_7 * m3 + 1.707_614_701_0 * s3;
            Some(ParsedColor {
                r: linear_to_srgb_u8(r_lin),
                g: linear_to_srgb_u8(g_lin),
                b: linear_to_srgb_u8(b_lin),
                a: alpha,
            })
        }
        _ => None,
    }
}

fn parse_rich_color(raw: &str) -> Option<ParsedColor> {
    let cleaned = strip_important(raw);
    crate::clipboard::color::parse_color(cleaned).or_else(|| parse_modern_css_color(cleaned))
}

fn extract_background_color(raw: &str) -> Option<ParsedColor> {
    let cleaned = strip_important(raw);
    if let Some(color) = parse_rich_color(cleaned) {
        return Some(color);
    }
    let mut depth = 0usize;
    let mut start = None;
    for (idx, ch) in cleaned.char_indices() {
        match ch {
            '(' => {
                if start.is_none() {
                    start = Some(idx);
                }
                depth += 1;
            }
            ')' => {
                depth = depth.saturating_sub(1);
            }
            c if c.is_whitespace() && depth == 0 => {
                if let Some(begin) = start.take() {
                    if let Some(color) = parse_rich_color(&cleaned[begin..idx]) {
                        return Some(color);
                    }
                }
            }
            _ => {
                if start.is_none() {
                    start = Some(idx);
                }
            }
        }
    }
    if let Some(begin) = start {
        return parse_rich_color(&cleaned[begin..]);
    }
    None
}

fn format_rich_color(color: &ParsedColor) -> String {
    if (color.a - 1.0).abs() < 0.0001 {
        format!("#{:02x}{:02x}{:02x}", color.r, color.g, color.b)
    } else {
        let rounded = (color.a.clamp(0.0, 1.0) * 1000.0).round() / 1000.0;
        let alpha = format!("{rounded:.3}")
            .trim_end_matches('0')
            .trim_end_matches('.')
            .to_string();
        format!("rgba({}, {}, {}, {alpha})", color.r, color.g, color.b)
    }
}

fn declarations(css: &str) -> Vec<(String, String)> {
    css.split(';')
        .filter_map(|part| part.split_once(':'))
        .map(|(key, value)| {
            (
                key.trim().to_ascii_lowercase(),
                strip_important(value).to_string(),
            )
        })
        .collect()
}
fn class_styles(document: &Html) -> HashMap<String, Vec<(String, String)>> {
    static RULE: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(r"\.([A-Za-z0-9_-]+)\s*\{([^}]*)\}").unwrap());
    let mut result = HashMap::new();
    for style in document.select(&Selector::parse("style").unwrap()).take(16) {
        let css: String = style
            .text()
            .collect::<String>()
            .chars()
            .take(65_536)
            .collect();
        for captures in RULE.captures_iter(&css).take(128 - result.len()) {
            let rules: Vec<_> = declarations(&captures[2])
                .into_iter()
                .filter(|(key, value)| {
                    let lower = value.to_ascii_lowercase();
                    matches!(
                        key.as_str(),
                        "color"
                            | "-webkit-text-fill-color"
                            | "background"
                            | "background-color"
                            | "font-weight"
                            | "font-style"
                            | "text-decoration"
                    ) && !value.is_empty()
                        && value.len() <= 2048
                        && !["url", "expression", "@import", "\\", "/*"]
                            .iter()
                            .any(|word| lower.contains(word))
                })
                .collect();
            if !rules.is_empty() {
                result.insert(captures[1].to_string(), rules);
            }
        }
        if result.len() >= 128 {
            break;
        }
    }
    result
}
fn in_preformatted(el: ElementRef<'_>) -> bool {
    el.value().name() == "pre"
        || el
            .ancestors()
            .filter_map(ElementRef::wrap)
            .any(|parent| parent.value().name() == "pre")
}

fn push_text_node(
    el: ElementRef<'_>,
    text: &str,
    style: &Run,
    runs: &mut Vec<Run>,
    budget: &mut Budget,
) {
    if !in_preformatted(el) && text.chars().all(char::is_whitespace) && text.contains('\n') {
        if runs.is_empty()
            || runs
                .last()
                .is_some_and(|run| run.text.ends_with('\n') || run.text.ends_with(' '))
        {
            return;
        }
        let mut r = style.clone();
        r.text = " ".into();
        add(runs, r, budget);
        return;
    }
    let mut r = style.clone();
    r.text = text.to_string();
    add(runs, r, budget);
}

fn trim_trailing_newlines(runs: &mut Vec<Run>) {
    while let Some(last) = runs.last_mut() {
        if !last.image.is_empty() {
            break;
        }
        let trimmed = last.text.trim_end_matches(['\n', '\r']);
        if trimmed.is_empty() {
            if last.text.chars().all(char::is_whitespace) {
                runs.pop();
            } else {
                break;
            }
        } else {
            if trimmed.len() != last.text.len() {
                last.text.truncate(trimmed.len());
            }
            break;
        }
    }
}

fn add(runs: &mut Vec<Run>, mut run: Run, budget: &mut Budget) {
    if budget.chars >= 16_384 || budget.runs >= 512 {
        return;
    }
    run.text = run.text.chars().take(16_384 - budget.chars).collect();
    budget.chars += run.text.chars().count();
    budget.runs += 1;
    runs.push(run);
}
fn styled(el: ElementRef<'_>, style: &Run, budget: &Budget) -> Run {
    let name = el.value().name();
    let mut style = style.clone();
    style.bold |= matches!(name, "b" | "strong" | "th" | "h1" | "h2" | "h3");
    style.italic |= matches!(name, "i" | "em");
    style.underline |= matches!(name, "u" | "a");
    style.mono |= matches!(name, "code" | "pre");
    if matches!(name, "h1" | "h2" | "h3") {
        style.size = 20.0;
    }
    let mut rules = declarations(el.value().attr("style").unwrap_or(""));
    // Match the WebView sanitizer: inline declarations win; the first
    // selected class supplying an absent property wins over later classes.
    let mut seen: HashSet<String> = rules.iter().map(|(key, _)| key.clone()).collect();
    for class in el.value().classes() {
        for (key, value) in budget.class_styles.get(class).into_iter().flatten() {
            if !budget.windows
                && !matches!(
                    key.as_str(),
                    "color" | "-webkit-text-fill-color" | "background" | "background-color"
                )
            {
                continue;
            }
            if seen.insert(key.clone()) {
                rules.push((key.clone(), value.clone()));
            }
        }
    }
    let mut element_color: Option<Option<String>> = None;
    let mut element_fill: Option<String> = None;
    let mut element_bg: Option<Option<String>> = None;
    for (key, value) in rules {
        match key.as_str() {
            "color" => {
                let lower = value.to_ascii_lowercase();
                if matches!(lower.as_str(), "" | "inherit" | "unset" | "currentcolor") {
                    continue;
                }
                if lower == "initial" {
                    element_color = Some(None);
                } else if let Some(parsed) = parse_rich_color(&value) {
                    if parsed.a > 0.0 {
                        element_color = Some(Some(format_rich_color(&parsed)));
                    }
                }
            }
            "-webkit-text-fill-color" => {
                let lower = value.to_ascii_lowercase();
                if matches!(
                    lower.as_str(),
                    "" | "inherit" | "unset" | "currentcolor" | "transparent"
                ) {
                    continue;
                }
                if let Some(parsed) = parse_rich_color(&value) {
                    if parsed.a > 0.0 {
                        element_fill = Some(format_rich_color(&parsed));
                    }
                }
            }
            "background-color" => {
                if let Some(parsed) = parse_rich_color(&value) {
                    element_bg = Some((parsed.a > 0.0).then(|| format_rich_color(&parsed)));
                }
            }
            "background" => {
                if let Some(parsed) = extract_background_color(&value) {
                    element_bg = Some((parsed.a > 0.0).then(|| format_rich_color(&parsed)));
                }
            }
            "font-weight" => {
                let bold = value == "bold" || value.parse::<u16>().is_ok_and(|v| v >= 600);
                if budget.windows {
                    style.bold = bold;
                } else {
                    style.bold |= bold;
                }
            }
            "font-style" => {
                if budget.windows {
                    style.italic = value == "italic";
                } else {
                    style.italic |= value == "italic";
                }
            }
            "text-decoration" if budget.windows => {
                style.underline = value.contains("underline");
                style.strike = value.contains("line-through");
            }
            "font-size" => {
                style.size = value
                    .trim_end_matches("px")
                    .trim_end_matches("pt")
                    .parse::<f64>()
                    .ok()
                    .filter(|size| size.is_finite())
                    .unwrap_or(14.0)
                    .mul_add(
                        if budget.windows && value.ends_with("pt") {
                            4.0 / 3.0
                        } else {
                            1.0
                        },
                        0.0,
                    )
                    .clamp(10.0, 26.0)
            }
            _ => {}
        }
    }
    if let Some(fill) = element_fill {
        style.color = fill;
    } else if let Some(color) = element_color {
        style.color = color.unwrap_or_default();
    }
    if let Some(Some(bg)) = element_bg {
        style.background = bg;
    }
    style
}
fn walk(
    el: ElementRef<'_>,
    style: &Run,
    runs: &mut Vec<Run>,
    budget: &mut Budget,
    render: &RichRenderPayload,
    depth: usize,
) {
    if depth > 32 || budget.runs >= 512 || (budget.windows && budget.chars >= 16_384) {
        return;
    }
    let name = el.value().name();
    if matches!(
        name,
        "script" | "style" | "iframe" | "object" | "svg" | "video"
    ) {
        return;
    }
    let mut style = styled(el, style, budget);
    if name == "img" {
        if let Some(resource) = el
            .value()
            .attr("src")
            .and_then(|src| render.resources.iter().find(|r| r.token == src))
        {
            style.image = resource.asset_path.clone();
            style.text = String::new();
            if budget.windows {
                let rules = declarations(el.value().attr("style").unwrap_or(""));
                let dimension = |name: &str, max: f64| {
                    rules
                        .iter()
                        .find(|(key, _)| key == name)
                        .map(|(_, value)| value.as_str())
                        .or_else(|| el.value().attr(name))
                        .and_then(|v| v.trim().trim_end_matches("px").parse::<f64>().ok())
                        .filter(|v| v.is_finite() && *v > 0.0)
                        .map(|v| v.min(max))
                        .unwrap_or(0.0)
                };
                style.image_width = dimension("width", 188.0);
                style.image_height = dimension("height", 100.0);
                if style.image_width <= 32.0
                    && style.image_height <= 32.0
                    && el
                        .ancestors()
                        .filter_map(ElementRef::wrap)
                        .any(|p| matches!(p.value().name(), "p" | "li"))
                {
                    style.image_width = 13.0;
                    style.image_height = 13.0;
                }
            }
            add(runs, style, budget);
        }
        return;
    }
    if name == "li" {
        let mut r = style.clone();
        r.text = if budget.windows {
            let depth = el
                .ancestors()
                .filter_map(ElementRef::wrap)
                .filter(|p| matches!(p.value().name(), "ul" | "ol"))
                .count()
                .saturating_sub(1)
                .min(16);
            let number = el
                .prev_siblings()
                .filter_map(ElementRef::wrap)
                .filter(|p| p.value().name() == "li")
                .take(512)
                .count()
                + 1;
            let ordered = el
                .parent()
                .and_then(ElementRef::wrap)
                .is_some_and(|p| p.value().name() == "ol");
            format!(
                "{}{}",
                "  ".repeat(depth),
                if ordered {
                    format!("{number}. ")
                } else {
                    "• ".into()
                }
            )
        } else {
            "• ".into()
        };
        add(runs, r, budget);
    }
    if budget.windows
        && matches!(name, "ul" | "ol")
        && runs.last().is_some_and(|run| !run.text.ends_with('\n'))
    {
        let mut line = style.clone();
        line.text = "\n".into();
        add(runs, line, budget);
    }
    if name == "br" {
        let mut r = style.clone();
        r.text = "\n".into();
        add(runs, r, budget);
        return;
    }
    for child in el.children() {
        if budget.windows && (budget.runs >= 512 || budget.chars >= 16_384) {
            break;
        }
        match child.value() {
            Node::Text(text) => {
                push_text_node(el, &text.text, &style, runs, budget);
            }
            Node::Element(_) => {
                if let Some(child) = ElementRef::wrap(child) {
                    walk(child, &style, runs, budget, render, depth + 1)
                }
            }
            _ => {}
        }
    }
    if matches!(name, "p" | "div" | "li" | "pre" | "h1" | "h2" | "h3" | "tr")
        && !runs.is_empty()
        && runs.last().is_some_and(|run| !run.text.ends_with('\n'))
    {
        let mut r = style;
        r.text = "\n".into();
        add(runs, r, budget);
    }
}
fn blocks(
    el: ElementRef<'_>,
    style: &Run,
    pending: &mut Vec<Run>,
    result: &mut Vec<Block>,
    budget: &mut Budget,
    render: &RichRenderPayload,
    depth: usize,
) {
    if depth > 32 || budget.runs >= 512 || budget.chars >= 16_384 {
        return;
    }
    let name = el.value().name();
    if matches!(
        name,
        "script" | "style" | "iframe" | "object" | "svg" | "video"
    ) {
        return;
    }
    let table_selector = Selector::parse("table").unwrap();
    if name == "table" {
        trim_trailing_newlines(pending);
        if !pending.is_empty() {
            result.push(Block {
                runs: std::mem::take(pending),
                rows: Vec::new(),
                spans: Vec::new(),
            });
        }
        let mut table = Block::default();
        let inherited = styled(el, style, budget);
        let mut occupied = [[false; 12]; 24];
        for (row_index, row) in el
            .select(&Selector::parse("tr").unwrap())
            .filter(|row| {
                row.ancestors()
                    .filter_map(ElementRef::wrap)
                    .find(|parent| parent.value().name() == "table")
                    .is_some_and(|parent| parent.id() == el.id())
            })
            .take(24)
            .enumerate()
        {
            let mut cells = Vec::new();
            let mut spans = Vec::new();
            let mut column = 0;
            for cell in row
                .children()
                .filter_map(ElementRef::wrap)
                .filter(|cell| matches!(cell.value().name(), "td" | "th"))
                .take(12)
            {
                if budget.windows {
                    while column < 12 && occupied[row_index][column] {
                        column += 1;
                    }
                    if column == 12 {
                        break;
                    }
                    let span = |name: &str, max: usize| {
                        cell.value()
                            .attr(name)
                            .and_then(|v| v.parse::<usize>().ok())
                            .unwrap_or(1)
                            .clamp(1, max)
                    };
                    let free = occupied[row_index][column..]
                        .iter()
                        .take_while(|used| !**used)
                        .count();
                    let column_span = span("colspan", free);
                    let row_span = span("rowspan", 24 - row_index);
                    for line in occupied.iter_mut().skip(row_index).take(row_span) {
                        for used in line.iter_mut().skip(column).take(column_span) {
                            *used = true;
                        }
                    }
                    spans.push(CellSpan {
                        column,
                        column_span,
                        row_span,
                    });
                    column += column_span;
                }
                let mut runs = Vec::new();
                walk(cell, &inherited, &mut runs, budget, render, depth + 1);
                trim_trailing_newlines(&mut runs);
                cells.push(runs);
            }
            if budget.windows {
                table.spans.push(spans);
            }
            if !cells.is_empty() || budget.windows {
                table.rows.push(cells);
            }
        }
        if !table.rows.is_empty() {
            result.push(table);
        }
    } else if el.select(&table_selector).next().is_none() {
        walk(el, style, pending, budget, render, depth);
    } else {
        let inherited = styled(el, style, budget);
        for child in el.children() {
            match child.value() {
                Node::Text(text) => {
                    push_text_node(el, &text.text, &inherited, pending, budget);
                }
                Node::Element(_) => {
                    if let Some(child) = ElementRef::wrap(child) {
                        blocks(
                            child,
                            &inherited,
                            pending,
                            result,
                            budget,
                            render,
                            depth + 1,
                        );
                    }
                }
                _ => {}
            }
        }
    }
}

pub(super) fn convert(render: &RichRenderPayload) -> Vec<Block> {
    convert_impl(render, false)
}

pub(super) fn convert_for_windows(render: &RichRenderPayload) -> Vec<Block> {
    convert_impl(render, true)
}

fn convert_impl(render: &RichRenderPayload, windows: bool) -> Vec<Block> {
    let document = Html::parse_fragment(&render.html);
    let mut budget = Budget {
        chars: 0,
        runs: 0,
        windows,
        class_styles: class_styles(&document),
    };
    let mut result = Vec::new();
    let mut runs = Vec::new();
    blocks(
        document.root_element(),
        &Run::default(),
        &mut runs,
        &mut result,
        &mut budget,
        render,
        0,
    );
    trim_trailing_newlines(&mut runs);
    if !runs.is_empty() {
        result.push(Block {
            runs,
            rows: Vec::new(),
            spans: Vec::new(),
        });
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nested_block_wrappers_do_not_produce_trailing_blank_lines() {
        let render = RichRenderPayload {
            html: "<div>\n  <div>\n    <div>\n      <pre><code>open -a \"Antigravity Tools.app\"\n</code></pre>\n    </div>\n  </div>\n</div>"
                .into(),
            resources: Vec::new(),
        };
        let blocks = convert(&render);
        let text: String = blocks
            .iter()
            .flat_map(|b| &b.runs)
            .map(|r| r.text.as_str())
            .collect();
        assert_eq!(text, "open -a \"Antigravity Tools.app\"");
    }

    #[test]
    fn paragraphs_keep_internal_line_breaks_and_pre_keeps_indentation() {
        let render = RichRenderPayload {
            html: "<div>\n  <p>First</p>\n  <p>Second</p>\n  <pre><code>fn main() {\n    let x = 1;\n}</code></pre>\n</div>"
                .into(),
            resources: Vec::new(),
        };
        let blocks = convert(&render);
        let text: String = blocks
            .iter()
            .flat_map(|b| &b.runs)
            .map(|r| r.text.as_str())
            .collect();
        assert_eq!(text, "First\nSecond\nfn main() {\n    let x = 1;\n}");
    }

    #[test]
    fn tables_do_not_drop_surrounding_text_or_later_tables() {
        let render = RichRenderPayload {
            html: "<p>前文</p><table><tr><td>甲</td></tr></table><p>中间</p><table><tr><td>乙</td></tr></table><p>结尾</p>".into(),
            resources: Vec::new(),
        };
        let blocks = convert(&render);
        let text: String = blocks
            .iter()
            .flat_map(|b| b.runs.iter().chain(b.rows.iter().flatten().flatten()))
            .map(|r| r.text.as_str())
            .collect();
        assert_eq!(blocks.iter().filter(|b| !b.rows.is_empty()).count(), 2);
        for expected in ["前文", "甲", "中间", "乙", "结尾"] {
            assert!(text.contains(expected));
        }
    }

    #[test]
    fn display_projection_is_bounded_and_does_not_include_scripts() {
        let render = RichRenderPayload {
            html: format!("<script>bad()</script><p>{}</p>", "字".repeat(20_000)),
            resources: Vec::new(),
        };
        let blocks = convert(&render);
        let text: String = blocks
            .iter()
            .flat_map(|b| &b.runs)
            .map(|r| r.text.as_str())
            .collect();
        assert!(text.chars().count() <= 16_384);
        assert!(!text.contains("bad()"));
    }

    #[test]
    fn windows_projection_keeps_the_existing_mac_contract_and_resource_limits() {
        let render = RichRenderPayload { html: "<style>.x{font-weight:bold;color:red}</style><p class='x' style='font-size:12pt'>Legacy</p><ol><li>Item</li></ol><table><tr><td colspan='2'>Cell</td></tr></table>".into(), resources: vec![] };
        let legacy = serde_json::to_value(convert(&render)).unwrap();
        let runs = legacy[0]["runs"].as_array().unwrap();
        assert_eq!(runs[0]["text"], "Legacy");
        assert_eq!(runs[0]["size"], 12.0);
        assert_eq!(runs[0]["bold"], false);
        assert_eq!(runs[0]["color"], "#ff0000");
        assert!(runs.iter().any(|r| r["text"] == "• "));
        assert!(!legacy.to_string().contains("spans"));
        assert!(!legacy.to_string().contains("strike"));
        let large = RichRenderPayload {
            html: format!(
                "<style>.x{{color:red}}</style><p class='x'>{}</p>",
                "字".repeat(20_000)
            ),
            resources: vec![],
        };
        let projected = convert_for_windows(&large);
        assert!(
            projected
                .iter()
                .flat_map(|b| &b.runs)
                .map(|r| r.text.chars().count())
                .sum::<usize>()
                <= 16_384
        );
        assert!(projected.iter().flat_map(|b| &b.runs).count() <= 512);
    }

    #[test]
    fn macos_resolves_class_colors_background_shorthand_and_text_fill() {
        let render = RichRenderPayload {
            html: concat!(
                "<style>",
                ".dark-code { color: #cccccc !important; background: #1e1e1e none; }",
                ".fill-white { color: black; -webkit-text-fill-color: hsl(0, 0%, 100%); }",
                "</style>",
                "<div class='dark-code'>agents-anywhere-</div>",
                "<span class='fill-white'>filled</span>"
            )
            .into(),
            resources: vec![],
        };
        let blocks = convert(&render);
        let runs: Vec<&Run> = blocks.iter().flat_map(|b| &b.runs).collect();
        let code = runs
            .iter()
            .find(|r| r.text == "agents-anywhere-")
            .expect("code run");
        assert_eq!(code.color, "#cccccc");
        assert_eq!(code.background, "#1e1e1e");
        let filled = runs.iter().find(|r| r.text == "filled").expect("fill run");
        assert_eq!(filled.color, "#ffffff");
    }

    #[test]
    fn transparent_background_and_inherit_color_preserve_parent_styles_without_leaking_rgba_zero() {
        let render = RichRenderPayload {
            html: concat!(
                "<div style='background-color: rgba(0, 0, 0, 0)'>\n",
                "  <span style='color: #111111'>Black ink</span>\n",
                "</div>",
                "<div style='color: #d4d4d4; background-color: #1e1e1e'>",
                "  <span style='color: inherit; background-color: transparent'>Inherited</span>",
                "</div>"
            )
            .into(),
            resources: vec![],
        };
        let blocks = convert(&render);
        let runs: Vec<&Run> = blocks.iter().flat_map(|b| &b.runs).collect();
        assert!(
            runs.iter()
                .all(|r| !r.background.contains("rgba(0, 0, 0, 0)")
                    && !r.background.eq_ignore_ascii_case("transparent")),
            "transparent backgrounds must not leak into native runs: {:?}",
            runs.iter()
                .map(|r| (&r.text, &r.background))
                .collect::<Vec<_>>()
        );
        let black = runs
            .iter()
            .find(|r| r.text == "Black ink")
            .expect("black run");
        assert_eq!(black.color, "#111111");
        assert_eq!(black.background, "");
        let inherited = runs
            .iter()
            .find(|r| r.text == "Inherited")
            .expect("inherited run");
        assert_eq!(inherited.color, "#d4d4d4");
        assert_eq!(inherited.background, "#1e1e1e");
    }

    #[test]
    fn modern_css_color_spaces_normalize_to_srgb_for_native_cards() {
        let render = RichRenderPayload {
            html: concat!(
                "<span style='color: oklch(0.88 0.01 260); background-color: color(srgb 0.12 0.13 0.16)'>modern</span>",
                "<span style='color: lightgray'>named</span>"
            )
            .into(),
            resources: vec![],
        };
        let blocks = convert(&render);
        let runs: Vec<&Run> = blocks.iter().flat_map(|b| &b.runs).collect();
        let modern = runs
            .iter()
            .find(|r| r.text == "modern")
            .expect("modern run");
        let fg = crate::clipboard::color::parse_color(&modern.color).expect("normalized oklch fg");
        assert!(
            fg.r > 200 && fg.g > 200 && fg.b > 200,
            "expected light oklch fg, got {fg:?}"
        );
        let bg =
            crate::clipboard::color::parse_color(&modern.background).expect("normalized srgb bg");
        assert!(
            bg.r < 50 && bg.g < 50 && bg.b < 60,
            "expected dark srgb bg, got {bg:?}"
        );
        let named = runs.iter().find(|r| r.text == "named").expect("named run");
        assert_eq!(named.color, "#d3d3d3");
    }
}
