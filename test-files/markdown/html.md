# HTML

<p align="center">
  <img src="../images/small.png" width="64" alt="logo"><br>
  <b>Centered</b> <i>text</i> <a href="https://example.com">link</a>
</p>

<details>
<summary>Closed <b>part</b></summary>

Markdown **inside** HTML.

- list

```js
code()
```

</details>

<details open><summary>Open</summary>Text</details>

<table>
  <thead><tr><th>A</th><th colspan="2">B</th></tr></thead>
  <tr><td rowspan="2">1</td><td>2</td><td>3</td></tr>
  <tr><td>4</td><td>5</td></tr>
</table>

Inline: <kbd>⌘</kbd>+<kbd>S</kbd> H<sub>2</sub>O x<sup>2</sup> <mark>mark</mark> <u>under</u> <s>strike</s> <del>del</del> <ins>ins</ins> <small>small</small> <abbr title="HyperText">HTML</abbr> <span style="color:red">red</span> <font color="blue">blue</font> <q>quote</q> <cite>cite</cite> <code>code **no bold**</code> <var>x</var> <samp>out</samp>

<ul><li>one<ul><li>two</li></ul></li></ul>
<ol start="5" type="a"><li>five</li></ol>
<dl><dt>Term</dt><dd>Definition</dd></dl>
<blockquote>quote</blockquote>
<pre>  kept
    spaces &lt;b&gt;</pre>
<hr>
<h3 id="own">HTML heading</h3>

<!-- comment --> visible <!-- comment
over lines --> visible

<!-- a comment

with an empty line -->

<script>document.write("must not run or show")</script>
<style>.must-not-show { color: red }</style>
<iframe src="https://example.com"></iframe>
<video src="missing.mp4" controls></video> <audio src="missing.mp3"></audio>
<svg width="20" height="20"><circle cx="10" cy="10" r="8"/></svg>
<picture><source media="(prefers-color-scheme: dark)" srcset="../images/wide.png"><img src="../images/photo.png" alt="picture"></picture>
<input type="checkbox" checked> <button onclick="alert(1)">button</button> <select><option>one</option></select>

<b>never closed

<unknown-tag attr='a "b"' c=d e>custom</unknown-tag> <a b='never closed

1 < 2 > 0, a<b, x</b>, <3, <>, </>, <!DOCTYPE html>, <?php echo 1 ?>, <![CDATA[ data ]]>

<div>
*not em: HTML block*
</div>

<div>

*em: an empty line ends the HTML*

</div>
