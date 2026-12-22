# Chat: a function that reverses words

**You:**

How do I reverse the words of a sentence in Python, but keep the spaces?

---

**Assistant:**

Great question! Here's a short function that does it:

```python
import re


def reverse_words(text: str) -> str:
    # Keep runs of spaces by splitting on them with a group.
    parts = re.split(r"(\s+)", text)
    return "".join(reversed(parts))


print(reverse_words("one  two three"))  # three two  one
```

### How it works

1. **`re.split` with a group** keeps the separators:
   - `"one  two"` becomes `["one", "  ", "two"]`
2. **`reversed`** goes through the list from the end
3. **`"".join`** puts the parts together

| Step | Value |
|------|-------|
| Input | `"one  two"` |
| Split | `["one", "  ", "two"]` |
| Output | `"two  one"` |

> **Note:** The time is $O(n)$, where $n$ is the length of the text.

The formula for the number of parts with $w$ words is:

$$
p = 2w - 1
$$

Would you like a version that works with **CJK text** too? 🚀

---

**You:**

yes pls, and explain `\s`

---

**Assistant:**

Sure! 中文 and 日本語 have no spaces between words, so you need a word splitter:

````markdown
Here is a fence inside a fence:

```python
words = ["今日", "は", "良い", "天気"]
print("".join(reversed(words)))
```
````

- `\s` matches a space, a tab `\t`, a newline `\n` and other white space
- `\S` is everything else

✅ **Summary**

- [x] Reverse with spaces
- [x] CJK text
- [ ] Tests

Let me know if you want tests as well!
