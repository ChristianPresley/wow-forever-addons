//! Reads a SavedVariables file that the game wrote, such as
//! `WTF/Account/<account>/SavedVariables/ForeverTrace.lua`.
//!
//! The game writes each saved variable as `Name = value`, where a value is a table, a string,
//! a number, a boolean or nil. This reads that subset of Lua as data. It runs no code.

use crate::error::{Error, Result};

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Nil,
    Bool(bool),
    Number(f64),
    Str(String),
    Table(Table),
}

#[derive(Debug, Clone, PartialEq)]
pub enum Key {
    Number(f64),
    Str(String),
    Bool(bool),
}

/// The entries of a table in file order. An entry without a key has the next list index.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Table {
    pub entries: Vec<(Key, Value)>,
}

impl Table {
    pub fn get(&self, name: &str) -> Option<&Value> {
        self.entries.iter().find(|(key, _)| matches!(key, Key::Str(text) if text == name)).map(|(_, value)| value)
    }

    /// The values with the keys 1, 2, 3 … in order, as a Lua `ipairs` gives them.
    pub fn list(&self) -> Vec<&Value> {
        let mut list = Vec::new();
        loop {
            let wanted = (list.len() + 1) as f64;
            let Some((_, value)) = self.entries.iter().find(|(key, _)| matches!(key, Key::Number(n) if *n == wanted)) else { break };
            if matches!(value, Value::Nil) {
                break;
            }
            list.push(value);
        }
        list
    }
}

impl Value {
    pub fn as_table(&self) -> Option<&Table> {
        match self {
            Value::Table(table) => Some(table),
            _ => None,
        }
    }

    pub fn as_str(&self) -> Option<&str> {
        match self {
            Value::Str(text) => Some(text),
            _ => None,
        }
    }

    pub fn as_f64(&self) -> Option<f64> {
        match self {
            Value::Number(number) => Some(*number),
            _ => None,
        }
    }

    pub fn as_bool(&self) -> bool {
        matches!(self, Value::Bool(true))
    }

    /// A field of a table value, or `None`.
    pub fn field(&self, name: &str) -> Option<&Value> {
        self.as_table().and_then(|table| table.get(name))
    }

    /// A string or a number as text, as the game would print it.
    pub fn text(&self) -> Option<String> {
        match self {
            Value::Str(text) => Some(text.clone()),
            Value::Number(number) if number.fract() == 0.0 && number.abs() < 1e15 => Some(format!("{}", *number as i64)),
            Value::Number(number) => Some(number.to_string()),
            Value::Bool(flag) => Some(flag.to_string()),
            _ => None,
        }
    }
}

const MAX_DEPTH: usize = 64;

struct Parser<'a> {
    text: &'a [u8],
    pos: usize,
}

impl<'a> Parser<'a> {
    fn fail(&self, what: &str) -> Error {
        let line = self.text[..self.pos.min(self.text.len())].iter().filter(|&&b| b == b'\n').count() + 1;
        Error::other(format!("The saved file cannot be read: {what} on line {line}."))
    }

    fn peek(&self) -> Option<u8> {
        self.text.get(self.pos).copied()
    }

    fn skip_space(&mut self) {
        loop {
            while self.peek().is_some_and(|b| b.is_ascii_whitespace()) {
                self.pos += 1;
            }
            if self.text[self.pos.min(self.text.len())..].starts_with(b"--") {
                self.pos += 2;
                if let Some(level) = self.long_bracket_level() {
                    let _ = self.long_string(level);
                } else {
                    while self.peek().is_some_and(|b| b != b'\n') {
                        self.pos += 1;
                    }
                }
                continue;
            }
            break;
        }
    }

    fn eat(&mut self, byte: u8) -> bool {
        self.skip_space();
        if self.peek() == Some(byte) {
            self.pos += 1;
            true
        } else {
            false
        }
    }

    fn name(&mut self) -> Option<String> {
        self.skip_space();
        let start = self.pos;
        if !self.peek().is_some_and(|b| b.is_ascii_alphabetic() || b == b'_') {
            return None;
        }
        while self.peek().is_some_and(|b| b.is_ascii_alphanumeric() || b == b'_') {
            self.pos += 1;
        }
        Some(String::from_utf8_lossy(&self.text[start..self.pos]).into_owned())
    }

    /// At `[` followed by `=`* and `[`: the number of `=`.
    fn long_bracket_level(&self) -> Option<usize> {
        if self.peek() != Some(b'[') {
            return None;
        }
        let mut at = self.pos + 1;
        while self.text.get(at) == Some(&b'=') {
            at += 1;
        }
        (self.text.get(at) == Some(&b'[')).then(|| at - self.pos - 1)
    }

    fn long_string(&mut self, level: usize) -> Result<String> {
        self.pos += level + 2;
        if self.peek() == Some(b'\r') {
            self.pos += 1;
        }
        if self.peek() == Some(b'\n') {
            self.pos += 1;
        }
        let close: Vec<u8> = std::iter::once(b']').chain(std::iter::repeat(b'=').take(level)).chain(std::iter::once(b']')).collect();
        let start = self.pos;
        while self.pos < self.text.len() {
            if self.text[self.pos..].starts_with(&close) {
                let body = String::from_utf8_lossy(&self.text[start..self.pos]).into_owned();
                self.pos += close.len();
                return Ok(body);
            }
            self.pos += 1;
        }
        Err(self.fail("a long string has no end"))
    }

    fn quoted(&mut self, quote: u8) -> Result<String> {
        self.pos += 1;
        let mut bytes = Vec::new();
        loop {
            let Some(byte) = self.peek() else { return Err(self.fail("a string has no end")) };
            self.pos += 1;
            match byte {
                b if b == quote => break,
                b'\n' => return Err(self.fail("a string has no end")),
                b'\\' => {
                    let Some(escape) = self.peek() else { return Err(self.fail("a string has no end")) };
                    self.pos += 1;
                    match escape {
                        b'n' => bytes.push(b'\n'),
                        b't' => bytes.push(b'\t'),
                        b'r' => bytes.push(b'\r'),
                        b'a' => bytes.push(7),
                        b'b' => bytes.push(8),
                        b'f' => bytes.push(12),
                        b'v' => bytes.push(11),
                        b'\n' => bytes.push(b'\n'),
                        b'\r' => {
                            if self.peek() == Some(b'\n') {
                                self.pos += 1;
                            }
                            bytes.push(b'\n');
                        }
                        b'0'..=b'9' => {
                            let mut code = u32::from(escape - b'0');
                            for _ in 0..2 {
                                match self.peek() {
                                    Some(digit @ b'0'..=b'9') => {
                                        code = code * 10 + u32::from(digit - b'0');
                                        self.pos += 1;
                                    }
                                    _ => break,
                                }
                            }
                            bytes.push(u8::try_from(code).map_err(|_| self.fail("an escape is too large"))?);
                        }
                        other => bytes.push(other),
                    }
                }
                other => bytes.push(other),
            }
        }
        Ok(String::from_utf8_lossy(&bytes).into_owned())
    }

    fn number(&mut self) -> Result<f64> {
        let start = self.pos;
        if self.peek() == Some(b'-') {
            self.pos += 1;
        }
        let rest = &self.text[self.pos..];
        if rest.len() >= 2 && rest[0] == b'0' && (rest[1] == b'x' || rest[1] == b'X') {
            self.pos += 2;
            let digits = self.pos;
            while self.peek().is_some_and(|b| b.is_ascii_hexdigit()) {
                self.pos += 1;
            }
            let value = u64::from_str_radix(std::str::from_utf8(&self.text[digits..self.pos]).unwrap_or(""), 16)
                .map_err(|_| self.fail("a number is not valid"))? as f64;
            return Ok(if self.text[start] == b'-' { -value } else { value });
        }
        while self.peek().is_some_and(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'+' || b == b'-') {
            let b = self.peek().unwrap_or(0);
            let previous = self.text[self.pos - 1];
            if (b == b'+' || b == b'-') && previous != b'e' && previous != b'E' {
                break;
            }
            self.pos += 1;
        }
        let text = std::str::from_utf8(&self.text[start..self.pos]).unwrap_or("");
        match text.to_ascii_lowercase().as_str() {
            "inf" => Ok(f64::INFINITY),
            "-inf" => Ok(f64::NEG_INFINITY),
            "nan" | "-nan" => Ok(f64::NAN),
            other => other.parse().map_err(|_| self.fail("a number is not valid")),
        }
    }

    fn value(&mut self, depth: usize) -> Result<Value> {
        if depth > MAX_DEPTH {
            return Err(self.fail("the tables are nested too deep"));
        }
        self.skip_space();
        match self.peek() {
            Some(b'{') => self.table(depth).map(Value::Table),
            Some(quote @ (b'"' | b'\'')) => self.quoted(quote).map(Value::Str),
            Some(b'[') => match self.long_bracket_level() {
                Some(level) => self.long_string(level).map(Value::Str),
                None => Err(self.fail("a value was expected")),
            },
            Some(b'-' | b'.' | b'0'..=b'9') => self.number().map(Value::Number),
            Some(_) => match self.name().as_deref() {
                Some("true") => Ok(Value::Bool(true)),
                Some("false") => Ok(Value::Bool(false)),
                Some("nil") => Ok(Value::Nil),
                Some("inf") => Ok(Value::Number(f64::INFINITY)),
                Some("nan") => Ok(Value::Number(f64::NAN)),
                _ => Err(self.fail("a value was expected")),
            },
            None => Err(self.fail("the file ends early")),
        }
    }

    fn table(&mut self, depth: usize) -> Result<Table> {
        self.pos += 1;
        let mut table = Table::default();
        let mut next_index = 1.0;
        loop {
            if self.eat(b'}') {
                return Ok(table);
            }
            self.skip_space();
            let key = if self.peek() == Some(b'[') && self.long_bracket_level().is_none() {
                self.pos += 1;
                let key = match self.value(depth + 1)? {
                    Value::Number(number) => Key::Number(number),
                    Value::Str(text) => Key::Str(text),
                    Value::Bool(flag) => Key::Bool(flag),
                    _ => return Err(self.fail("a table key is not valid")),
                };
                if !self.eat(b']') || !self.eat(b'=') {
                    return Err(self.fail("`] =` was expected"));
                }
                Some(key)
            } else {
                let save = self.pos;
                match self.name() {
                    Some(name) if self.eat(b'=') => Some(Key::Str(name)),
                    _ => {
                        self.pos = save;
                        None
                    }
                }
            };
            let value = self.value(depth + 1)?;
            let key = key.unwrap_or_else(|| {
                let key = Key::Number(next_index);
                next_index += 1.0;
                key
            });
            table.entries.push((key, value));
            if !self.eat(b',') && !self.eat(b';') {
                if self.eat(b'}') {
                    return Ok(table);
                }
                return Err(self.fail("`,` or `}` was expected"));
            }
        }
    }
}

/// Reads the assignments `Name = value` of a SavedVariables file, in file order.
pub fn parse(text: &str) -> Result<Vec<(String, Value)>> {
    let mut parser = Parser { text: text.as_bytes(), pos: 0 };
    if parser.text.starts_with(&[0xEF, 0xBB, 0xBF]) {
        parser.pos = 3;
    }
    let mut variables = Vec::new();
    loop {
        parser.skip_space();
        if parser.peek().is_none() {
            return Ok(variables);
        }
        let Some(name) = parser.name() else { return Err(parser.fail("a variable name was expected")) };
        if !parser.eat(b'=') {
            return Err(parser.fail("`=` was expected"));
        }
        let value = parser.value(0)?;
        variables.push((name, value));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_what_the_game_writes() {
        let text = "\nForeverTraceDB = {\n[\"version\"] = 1,\n[\"errors\"] = {\n{\n[\"message\"] = \"Interface/AddOns/X.lua:3: \\\"bad\\\"\\nnext\",\n[\"count\"] = 2,\n[\"ours\"] = true,\n}, -- [1]\n},\n[\"ratio\"] = -1.5e-3,\nkey = 'x', [3] = nil,\n}\nOther = 0x10\n";
        let vars = parse(text).unwrap();
        assert_eq!(vars.len(), 2);
        let db = &vars[0].1;
        assert_eq!(db.field("version").and_then(Value::as_f64), Some(1.0));
        let errors = db.field("errors").and_then(Value::as_table).unwrap().list();
        assert_eq!(errors.len(), 1);
        assert_eq!(errors[0].field("message").and_then(Value::as_str), Some("Interface/AddOns/X.lua:3: \"bad\"\nnext"));
        assert!(errors[0].field("ours").unwrap().as_bool());
        assert_eq!(db.field("ratio").and_then(Value::as_f64), Some(-0.0015));
        assert_eq!(db.field("key").and_then(Value::as_str), Some("x"));
        assert_eq!(vars[1].1, Value::Number(16.0));
    }

    #[test]
    fn decimal_escapes_and_long_strings() {
        let vars = parse("A = { \"\\124cff00\\233\", [[line\n]] }").unwrap();
        let list: Vec<String> = vars[0].1.as_table().unwrap().list().iter().filter_map(|v| v.text()).collect();
        assert_eq!(list[0].as_bytes()[0], b'|');
        assert_eq!(list[1], "line\n");
    }

    #[test]
    fn broken_files_are_errors_not_panics() {
        for text in ["A = {", "A = \"x", "A = {[1] 2}", "= 1", "A = {{{{", "A = [=[x"] {
            assert!(parse(text).is_err(), "{text}");
        }
    }
}
