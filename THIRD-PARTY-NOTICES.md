# Third-party notices

Portal and Haven include software of other projects. This file names each of these projects and
gives its license. Each row says which part includes the software.

There is no release yet, so nobody gets a built program from us. Before the first release, this file
gets the full text of each license, also for the projects that libghostty-vt and GhosttyKit include
themselves.

| Project | Version | License | Use |
| --- | --- | --- | --- |
| [libghostty-vt](#libghostty-vt) | 1.0.2 | MIT | The copy of the screen in `haven-keeper` |
| [Swift Argument Parser](#swift-argument-parser) | 1.8.2 | Apache 2.0 | The arguments of `haven` and `haven-keeper` |
| [GhosttyKit](#ghosttykit) | 2.2.2026113001 | MIT | The terminal view of Portal |
| [DisplayLink](#displaylink) | 3.0.1 | MIT | GhosttyKit uses it to draw |
| [Inconsolata](#inconsolata) | 3.001 | SIL Open Font License 1.1 | The font of the terminal in Portal for the iPhone |

## libghostty-vt

The terminal engine of [Ghostty](https://github.com/ghostty-org/ghostty) as a library.
`Config/ghostty-vt.sh` builds it from the source of Ghostty.

libghostty-vt includes software of other projects. Their licenses are in the repository of Ghostty.

```
MIT License

Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Swift Argument Parser

[Swift Argument Parser](https://github.com/apple/swift-argument-parser) of Apple Inc. and the Swift
project authors. The license is the Apache License 2.0 with the Runtime Library Exception:
https://github.com/apple/swift-argument-parser/blob/main/LICENSE.txt

## GhosttyKit

[GhosttyKit](https://github.com/Lakr233/libghostty-spm) of Lakr233 is a Swift package with a built
copy of the terminal engine of [Ghostty](https://github.com/ghostty-org/ghostty). Portal uses one
exact version of it. The license of the package is the MIT License, copyright (c) 2026 @Lakr233.

The built copy includes Ghostty and software of other projects. Ghostty has the MIT License above.
The repository of the package names each other project with its license.

## DisplayLink

[DisplayLink](https://github.com/Lakr233/DisplayLink) of Lakr Aream. The license is the MIT License,
copyright (c) 2024 Lakr Aream.

## Inconsolata

[Inconsolata](https://github.com/cyrealtype/Inconsolata) is a font, copyright 2006 The Inconsolata
Project Authors. Portal for the iPhone has the files `Inconsolata-Regular.ttf` and
`Inconsolata-Bold.ttf` inside, because iOS does not have this font. The license is the SIL Open Font
License, Version 1.1: https://openfontlicense.org
