import unittest
from pathlib import Path

import gen_vendor


class SoldItemsTest(unittest.TestCase):
    def test_an_item_needs_a_vendor_row(self):
        sold = gen_vendor.sold_items([{"item": "2318"}], [{"item": "4400"}])
        self.assertEqual(sold, {2318, 4400})
        self.assertNotIn(15409, sold)

    def test_the_deeprock_salts_are_not_bundled(self):
        data = (Path(__file__).resolve().parent.parent / "Data" / "Vendor.lua").read_text(encoding="utf-8")
        for item in (8150, 15409):
            self.assertNotRegex(data, rf"\[{item}\]")


if __name__ == "__main__":
    unittest.main()
