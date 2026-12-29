function fee(grams) { return grams <= 500 ? 3.9 : grams <= 2000 ? 4.9 : 7.4; }
function words(state) { return { "Out for delivery": "With the driver now" }[state] || state; }
