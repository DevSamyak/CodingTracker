const platforms = {
  codeforces: {
    name: 'Codeforces',
    color: '#1D4ED8',
    accent: '#1F8DD6',
    site: 'https://codeforces.com/contests',
    svg: '<rect x="2" y="8" width="5" height="14" rx="1" fill="#ffcb40"/><rect x="9" y="2" width="6" height="20" rx="1" fill="#58a6ff"/><rect x="17" y="12" width="5" height="10" rx="1" fill="#ff6464"/>',
  },
  leetcode: {
    name: 'LeetCode',
    color: '#D97706',
    accent: '#FFA116',
    site: 'https://leetcode.com/contest/',
    svg: '<path d="M16 2 5 13q-2 2 0 4l4 4q3 2 6 0l2-2M9 9q4-5 9 0" fill="none" stroke="#ffa116" stroke-width="3.5" stroke-linecap="round"/><path d="M11 14h10" stroke="currentColor" stroke-width="3" stroke-linecap="round"/>',
  },
  codechef: {
    name: 'CodeChef',
    color: '#9A3412',
    accent: '#5B4638',
    site: 'https://www.codechef.com/contests',
    svg: '<path d="M6 15c-7-1-6-10 1-10q5-8 10 0c7 0 8 9 1 10v6H6z" fill="#f7e2cf" stroke="#5b4638" stroke-width="1.6"/><path d="M6 17h12M10 16l-1-6m5 6 1-6" stroke="#5b4638" stroke-width="2"/>',
  },
  atcoder: {
    name: 'AtCoder',
    color: '#1E293B',
    accent: '#fff',
    site: 'https://atcoder.jp/contests/',
    svg: '<path d="M2 21 10 3h4l8 18h-5l-1-4H8l-1 4zm8-8h4l-2-6z" fill="currentColor" fill-rule="evenodd"/>',
  },
}
const platformIds = Object.keys(platforms)
const coachIds = ['codeforces', 'atcoder', 'leetcode']
const accents = {
  monochrome: ['Default', '#181A20', '#F8FAFC', '#E6E8EF', '#20232E'],
  blue: ['Cobalt', '#2563EB', '#60A5FA', '#DBEAFE', '#1E3A8A'],
  emerald: ['Emerald', '#059669', '#34D399', '#D1FAE5', '#064E3B'],
  violet: ['Violet', '#7C3AED', '#A78BFA', '#EDE9FE', '#4C1D95'],
  rose: ['Rose', '#E11D48', '#FB7185', '#FFE4E6', '#881337'],
  amber: ['Amber', '#D97706', '#FBBF24', '#FEF3C7', '#78350F'],
}
