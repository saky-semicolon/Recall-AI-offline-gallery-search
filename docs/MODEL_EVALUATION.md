# Model evaluation

All figures here are for **vision only**: no text recognition was involved. They were
measured on a desktop CPU with two public photo sets:

- **Captions:** Flickr 1K, 1,000 photos with five captions each. "Top k" is how often
  the right photo is among the first k results.
- **Objects:** 2,000 COCO photos in which people labelled 80 kinds of object. The query
  is the bare word, such as "dog". mAP is the overall ranking quality. "Edge objects" are
  mostly outside the middle square of the photo; the figure is how often such a photo
  scores above 95% of the photos without the object.

| Version | Captions top 1 / 5 / 10 | Objects mAP | Edge objects |
|---|---|---|---|
| 1.0: MobileCLIP-S2, middle square | 73.3 / 92.3 / 95.8% | 59.9 | 23.8% |
| MobileCLIP-S2, whole photo | 74.3 / 92.1 / 95.7% | 59.4 | 30.3% |
| MobileCLIP2-S2, middle square | 74.9 / 93.0 / 95.9% | 66.5 | 32.5% |
| **1.1: MobileCLIP2-S2, whole photo** | **75.8 / 92.9 / 95.9%** | **66.5** | **37.6%** |

The edge figures used "a dog" rather than "dog" as wording. The 1.1 row was measured with the bundled files, except for the edge figure.
In 1.1, 88% of the first ten results for an object are correct.

- The whole photo is squeezed into a square. On very tall images (9:20) this scored the
  same as cropping (55.5 against 56.1 mAP).
- Averaging two to four views of each photo gained at most 1.6 points for at least twice
  the work, so it is not used.
- Weights are stored as FP16 (images) and INT8 (text) and expanded when loaded. The
  published INT8 image encoder of MobileCLIP-S0 was broken (0.2% top 1).

## Best, possible and no match

Thresholds were chosen on half the object types and checked on the other half, in
galleries of 500 photos.

| Best score | Heading | Object missing from the gallery, yet shown this way |
|---|---|---|
| 0.25 or more | Best matches | 14% (tuning half), 27% (checking half) |
| 0.21 to 0.25 | Possible matches | 45%, 30% |
| below 0.21 | No close match | 41%, 43% |

With a score of 0.25 or more, 90% of the photos under "Best matches" were correct in both
halves. Version 1.0 reached 74%, and claimed a best match for 48% of missing objects.
Comparing the query with 373 other everyday descriptions did not detect missing objects
any better.

## Looks and text

Text in a photo adds to its score. For a single word that clearly matches something
visible, it adds little: "dog" must not return a receipt for a hot dog. The cost is that a
screenshot containing such a word can appear under "Less likely"; a second word fixes it.

Documents: a margin of 0.03 finds all 100 test receipts and mislabels 0.1% of the caption
photos and 0.5% of the object photos.
