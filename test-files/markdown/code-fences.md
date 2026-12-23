# Code

## swift

```swift
import AppKit

/// A document.
@MainActor final class Doc: NSDocument {
    let name = "a \(1 + 2) b"
    var x: Int? { nil } // comment
}
```

## rust

```rust
fn main() -> Result<(), Box<dyn Error>> {
    let s = r#"raw "text""#;
    println!("{s:?} {}", 'a'); // comment
    Ok(())
}
```

## python

```python
class A:
    """Doc."""
    def f(self, x: int = 0x1F) -> str:
        return f"{x!r} {self}"  # comment
```

## javascript

```javascript
const f = async (a) => `${await a}`; // comment
/* block */ let re = /a[/]b/g;
```

## typescript

```typescript
interface A<T> { x?: T; readonly y: string[] }
type B = keyof A<number>;
```

## jsx

```jsx
const A = () => <div className="a">{x && <B/>}</div>;
```

## json

```json
{"a": [1, -2.5e3, true, null], "b": {"c": "\u00e9"}}
```

## yaml

```yaml
a: 1
b:
  - x
  - 'y'
c: |
  text
# comment
```

## toml

```toml
[a]
b = "c"
d = 2026-01-01T00:00:00Z
```

## html

```html
<!doctype html>
<p class="a">text &amp; <!-- comment --></p>
<script>let a = 1</script>
```

## css

```css
.a > b:hover { color: #ff8800; margin: 0 1.5em } /* comment */
```

## sql

```sql
SELECT a, COUNT(*) FROM b WHERE c = 'd''e' -- comment
GROUP BY a;
```

## bash

```bash
#!/bin/bash
for f in *.md; do echo "$f" "${f%.md}"; done # comment
cat <<EOF
# text
EOF
```

## c

```c
#include <stdio.h>
int main(void) { printf("%d\n", 0x1F); return 0; } /* comment */
```

## cpp

```cpp
template <typename T> auto f(T&& t) -> decltype(t) { return R"(raw)", t; }
```

## csharp

```csharp
var s = $"a {b}"; // comment
record R(int A);
```

## java

```java
public class A { @Override public String toString() { return "a"; } }
```

## kotlin

```kotlin
fun main() = println("a ${1 + 2}") // comment
```

## go

```go
package main

func main() { ch := make(chan int); go func() { ch <- 1 }(); <-ch }
```

## ruby

```ruby
def a(b:) = puts "#{b}" # comment
%w[a b].each(&:upcase)
```

## php

```php
<?php echo "a $b {$c['d']}"; // comment
```

## perl

```perl
my %h = (a => 1); $h{a} =~ s/a/b/g; # comment
```

## lua

```lua
local t = { a = 1 } -- comment
print(#t, [[long]])
```

## haskell

```haskell
main :: IO ()
main = mapM_ print [x | x <- [1..3]] -- comment
```

## scala

```scala
case class A(b: Int) // comment
```

## r

```r
x <- c(1, 2) # comment
```

## dockerfile

```dockerfile
FROM alpine
RUN echo a && \
    echo b
```

## makefile

```makefile
all: a
	@echo $@ # comment
```

## diff

```diff
--- a
+++ b
@@ -1 +1 @@
-old
+new
```

## latex

```latex
\begin{a} $x^2$ % comment
\end{a}
```

## powershell

```powershell
Get-ChildItem | Where-Object { $_.Name -like "*.md" } # comment
```

## asm

```asm
mov x0, #1 ; comment
```

## ini

```ini
[a]
b=c ; comment
```

## xml

```xml
<?xml version="1.0"?><a b="c"/>
```

## regex

```regex
^(?<a>[^\s]+)$
```

## markdown

```markdown
# heading
- [ ] task
```

## text

```text
plain
```

## no-such-language

```no-such-language
unknown
```

## Python title="a.py" {1,3-4}

```Python title="a.py" {1,3-4}
print('info string with more words')
```

## {.python .number}

```{.python .number}
print('attributes')
```

## C++

```C++
int a;
```

## 日本語

```日本語
言語名
```

## No language

```
no language
```

## Forms

````markdown
```js
three inside four
```
````

~~~js
tildes
~~~

~~~ js ```
backticks after tildes
~~~

  ```text
  indented by two
 kept
  ```

- ```text
  in a list
  ```

> ```text
> in a quote
> ```

```text

empty lines above and below

```

```
```

`inline` `` ` `` ``` `` ``` ` a ` `a
b` `never closed

    indented code

    after an empty line
	with a tab

```text
	tab	tab
trailing spaces   
```   

```text
a very long line 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 
```

```swift
let name = "变量 متغير משתנה 😀" // комментарий
```

```never closed
the last fence has no end
