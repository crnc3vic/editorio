# CommonMark in one file

A paragraph has one or more lines
that belong together. A line with two spaces at the end  
breaks here, and a backslash\
breaks too.

Second heading form
===================

Third
---

## Closed heading ##

#Not a heading (no space)

####### Not a heading (seven marks)

*emphasis* _emphasis_ **strong** __strong__ ***both*** `code` ``code with ` inside``

[inline](https://example.com "title") · [reference][ref] · [collapsed][] · [shortcut] · <https://example.com> · <mail@example.com>

![image](../images/small.png "A small image") ![by reference][picture]

> A quote
>
> > inside a quote
>
> - with a list
>
>       and code in it

* star
+ plus
- minus

1. one
2. two
   continued

   Second paragraph of two.

       code in two

3) a new list with another mark

    indented code
    	with a tab

```
fenced code
```

~~~ info string
tilde fence
~~~

***
---
___
 * * *

<div align="center">
  <b>HTML block</b>
</div>

Inline <kbd>⌘</kbd> <!-- comment --> HTML, entities &amp; &copy; &#8364; &#x1F600; &unknown;

\*not emphasis\* \# \[ \] \` \\ \_ \{ \} \! \. \- \+ \( \) \< \> \| \~ \" \'

[ref]: https://example.com/reference 'Reference title'
[collapsed]: <https://example.com/with spaces>
[shortcut]: https://example.com
  (Title on the next line)
[picture]: ../images/one-pixel.png
