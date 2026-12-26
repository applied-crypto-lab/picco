#!/bin/bash

print_usage() {
  printf "Usage: $0 -m <user program> <SMC config>\n"
  printf "       $0 -t <user program> <SMC config> [<input file 1> ... <input file M>]\n"
  printf "       $0 -d <user program> <SMC config> [<pubkey file 1> ... <pubkey file n>]\n"
  printf "       $0 -I <input party ID> <user program> <input file>\n"
  printf "If picco is not in ../compiler/bin, start with -p <path to picco>.\n"
}
#  [-S (Shamir SS)]\n"

mode=""
flag=""
bin="../compiler/bin"
while getopts ":tdmI:p:" option; do
  case $option in
    t)
      flag="-t"
      mode="-DDEPLOYMENT=ON"   # Previously triggered by -d
      ;;
    d)
      flag="-d"
      mode="-DDEPLOYMENT=ON"  # New decryption-only mode
      ;;
    m)
      flag="-m"
      mode="-DDEPLOYMENT=OFF"  # Manual/test mode
      ;;
    I)
      flag="-I"
      party="$OPTARG"
      ;;
    p)
      bin="$OPTARG"
      ;;
    \?)
      echo "Illegal option: -$OPTARG"
      print_usage
      exit 1
      ;;
  esac
done

shift $((OPTIND - 1))
if test -z "$flag" || test "$#" -lt 2 || [[ "$flag" == -[mI] && "$#" -gt 2 ]]; then
    print_usage
    exit 1
fi

fname=$(basename "$1" .c)
config_file="$fname-config"

make_shares() {
  shares="$fname-input$1-party"
  # picco-utility also ends with 0 if the program reads nothing from this party
  "$bin/picco-utility" -I "$1" "$2" "$config_file" "$shares" && test -s "${shares}1" && return
  echo "Error: no shares of input party $1 from $2"
  return 1
}

if test "$flag" = "-I"; then
    make_shares "$party" "$2"
    exit
fi

"$bin/picco" "$flag" "$1" "$2" "$fname" "$config_file" || exit 1
shift 2

for file in "$@"; do
    test -f "$file" || { echo "Error: $file does not exist"; exit 1; }
done

# Parse user_program_config(utility_config)
bits=""
technique=""

parse_config() {
  while IFS=: read -r key value; do
    # Remove any leading/trailing whitespace from the key and value
    key=$(echo "$key" | xargs)
    value=$(echo "$value" | xargs)
    case $key in
      bits)
        bits="$value"
        ;;
      technique)
        technique="$value"
        ;;
    esac
  done < "$config_file"
}

parse_config

# Set bits_flag based on the bits value
if [ "$bits" -le 32 ]; then
  bits_flag="-DUSE_32=ON -DUSE_64=OFF -DUSE_128=OFF"
elif [ "$bits" -le 64 ]; then
  bits_flag="-DUSE_32=OFF -DUSE_64=ON -DUSE_128=OFF"
elif [ "$bits" -le 128 ]; then
  bits_flag="-DUSE_32=OFF -DUSE_64=OFF -DUSE_128=ON"
else
  # For bits > 128, error out
  echo "Error: Ring size $bits exceeds maximum supported (128 bits)"
  exit 1
fi

# Handle technique values
case $technique in
  1)
    technique_flag="-DSHAMIR=OFF -DRSS=ON"
    ;;
  2)
    technique_flag="-DSHAMIR=ON -DRSS=OFF"
    ;;
esac



cp ".CMAKE_TEMPLATE" "CMakeLists.txt"

os=$(uname) 

if [ "$os" == "Darwin" ]; then   
  sed -i '' "s/XXXXX/$fname/g" CMakeLists.txt
elif [ "$os" == "Linux" ]; then   
  sed -i "s/XXXXX/$fname/g" CMakeLists.txt
else   
  echo "Unknown OS detected"
fi


mkdir -p build
cd build

cmake -Wno-dev -DCMAKE_BUILD_TYPE=Release $mode $bits_flag $technique_flag ..
make -j8 || exit 1
cd ..

if test "$flag" = "-t"; then
    party=1
    for input in "$@"; do
        make_shares "$party" "$input" || exit 1
        party=$((party + 1))
    done
elif test "$flag" = "-d" && test "$#" -gt 0; then
    "$bin/picco-web" -G "$config_file" "$fname-web.json" "$@"
fi
