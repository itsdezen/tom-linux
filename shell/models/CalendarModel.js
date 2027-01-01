// A month as rows of days. Months count from 0 and weekdays from 0 for Sunday,
// as in Date.

function shift(year, month, by) {
  var date = new Date(year, month + by, 1)
  return { year: date.getFullYear(), month: date.getMonth() }
}

// Six weeks, so that the panel keeps its height from month to month.
function weeks(year, month, firstDay) {
  var lead = (new Date(year, month, 1).getDay() - firstDay + 7) % 7
  var rows = []
  for (var week = 0; week < 6; week++) {
    var row = []
    for (var day = 0; day < 7; day++) {
      var date = new Date(year, month, 1 - lead + week * 7 + day)
      row.push({ day: date.getDate(), month: date.getMonth(), year: date.getFullYear(), inside: date.getMonth() === month })
    }
    rows.push(row)
  }
  return rows
}

function weekdays(firstDay) {
  return [0, 1, 2, 3, 4, 5, 6].map(function(offset) { return (firstDay + offset) % 7 })
}

function isSame(cell, date) {
  return cell.day === date.getDate() && cell.month === date.getMonth() && cell.year === date.getFullYear()
}

if (typeof module !== "undefined") {
  module.exports = { shift: shift, weeks: weeks, weekdays: weekdays, isSame: isSame }
}
