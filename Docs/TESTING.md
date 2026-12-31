# Testing

```
Scripts/test.sh
```

Every test file is made on the spot in a temporary folder. No real book is used or stored here.

## Screens

```
Scripts/demo/render.sh <new folder> <digby-book> <DigbyBookApp>
```

This makes a demo library from public-domain passages, then saves a picture of every screen, light and dark. `DIGBY_BOOK_SIZE=980x660` captures the smallest window.

`DIGBY_BOOK_LIBRARY=<folder>` runs the app on another library, with its own settings, so testing never touches yours.

## By hand before a release

- Drag files from Finder, and use Services > Convert with Digby.
- Stop a long conversion, then start it again.
- Check the main screens with VoiceOver and with the keyboard alone.
