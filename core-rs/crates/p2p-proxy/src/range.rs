use std::ops::Range;

/// Single byte range, converted to a half-open interval. Unknown and multiple
/// ranges are rejected instead of amplifying one request into many seeks.
pub fn parse_range(value: &str, size: u64) -> Option<Range<u64>> {
    let (unit, spec) = value.trim().split_once('=')?;
    if !unit.eq_ignore_ascii_case("bytes") || size == 0 {
        return None;
    }
    let (a, b) = spec.split_once('-')?;
    let number = |s: &str| {
        if s.bytes().all(|c| c.is_ascii_digit()) {
            s.parse::<u64>().ok()
        } else {
            None
        }
    };
    let (start, end) = if a.is_empty() {
        (size.saturating_sub(number(b)?), size)
    } else {
        (
            number(a)?,
            if b.is_empty() {
                size
            } else {
                number(b)?.saturating_add(1).min(size)
            },
        )
    };
    (start < end).then_some(start..end)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn inclusive_suffix_and_clip() {
        for (r, span) in [
            ("bytes=0-0", 0..1),
            ("bytes=9-", 9..10),
            ("bytes=-3", 7..10),
            ("bytes=-30", 0..10),
            ("BYTES=1-99", 1..10),
        ] {
            assert_eq!(parse_range(r, 10), Some(span));
        }
        assert_eq!(
            parse_range("bytes=4294967296-", 1 << 34),
            Some(4294967296..1 << 34)
        );
        assert_eq!(parse_range("bytes=1-18446744073709551615", 10), Some(1..10));
    }
    #[test]
    fn invalid_or_empty() {
        for r in [
            "bytes=10-",
            "bytes=5-2",
            "bytes=-0",
            "bytes=-",
            "bytes=+1-",
            "bytes=1-2,3-4",
            "items=3-4",
            "bytes=18446744073709551616-",
        ] {
            assert_eq!(parse_range(r, 10), None, "{r}");
        }
        assert_eq!(parse_range("bytes=0-", 0), None);
    }
}
