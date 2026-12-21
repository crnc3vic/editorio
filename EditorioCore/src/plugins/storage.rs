// EditorioCore — what a plugin remembers
//
// A JSON object per plugin. The app keeps the file; the engine only sees the values.
// The conversion has a depth limit because a script can nest tables without end.

use mlua::{Error, Lua, Result, Table, Value};
use serde_json::{Map, Number, Value as Json};

const DEPTH: usize = 32;

pub fn to_json(value: &Value, depth: usize) -> Result<Json> {
    if depth > DEPTH {
        return Err(Error::runtime("this table is nested too deeply to store"));
    }
    match value {
        Value::Nil => Ok(Json::Null),
        Value::Boolean(value) => Ok(Json::Bool(*value)),
        Value::Integer(value) => Ok(Json::Number((*value).into())),
        // Lua has one kind of number; 3 stays 3 in the file, not 3.0.
        Value::Number(value) if value.fract() == 0.0 && value.abs() < 9e15 => {
            Ok(Json::Number((*value as i64).into()))
        }
        Value::Number(value) => Number::from_f64(*value)
            .map(Json::Number)
            .ok_or_else(|| Error::runtime("only finite numbers can be stored")),
        Value::String(value) => Ok(Json::String(super::text::string(value))),
        Value::Table(table) => table_to_json(table, depth),
        other => Err(Error::runtime(format!(
            "a {} cannot be stored",
            other.type_name()
        ))),
    }
}

fn table_to_json(table: &Table, depth: usize) -> Result<Json> {
    let length = table.raw_len();
    if length > 0 {
        let mut list = Vec::with_capacity(length.min(4096));
        for index in 1..=length {
            list.push(to_json(&table.raw_get(index)?, depth + 1)?);
        }
        if table.clone().pairs::<Value, Value>().count() != length {
            return Err(Error::runtime(
                "a stored table is a list or has names, not both",
            ));
        }
        return Ok(Json::Array(list));
    }
    let mut map = Map::new();
    for pair in table.clone().pairs::<Value, Value>() {
        let (key, value) = pair?;
        let Value::String(key) = key else {
            return Err(Error::runtime("the names in a stored table must be text"));
        };
        map.insert(super::text::string(&key), to_json(&value, depth + 1)?);
    }
    Ok(Json::Object(map))
}

pub fn to_lua(lua: &Lua, value: &Json) -> Result<Value> {
    Ok(match value {
        Json::Null => Value::Nil,
        Json::Bool(value) => Value::Boolean(*value),
        Json::Number(value) => Value::Number(value.as_f64().unwrap_or(0.0)),
        Json::String(value) => Value::String(lua.create_string(value)?),
        Json::Array(list) => {
            let table = lua.create_table()?;
            for (index, value) in list.iter().enumerate() {
                table.raw_set(index + 1, to_lua(lua, value)?)?;
            }
            Value::Table(table)
        }
        Json::Object(map) => {
            let table = lua.create_table()?;
            for (key, value) in map {
                table.raw_set(key.as_str(), to_lua(lua, value)?)?;
            }
            Value::Table(table)
        }
    })
}
